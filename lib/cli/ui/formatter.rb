# typed: true
# frozen_string_literal: true

require('cli/ui')

module CLI
  module UI
    class Formatter
      # Available mappings of formattings
      # To use any of them, you can use {{<key>:<string>}}
      # There are presentational (colours and formatters)
      # and semantic (error, info, command) formatters available
      #
      SGR_MAP = {
        # presentational
        'red' => '31',
        'green' => '32',
        'yellow' => '33',
        # default blue is low-contrast against black in some default terminal color scheme
        'blue' => '94', # 9x = high-intensity fg color x
        'magenta' => '35',
        'cyan' => '36',
        'gray' => '38;5;244',
        'orange' => '38;5;214',
        'white' => '97',
        'bold' => '1',
        'italic' => '3',
        'underline' => '4',
        'strikethrough' => '9',
        'reset' => '0',

        # semantic
        'error' => '31', # red
        'success' => '32', # success
        'warning' => '33', # yellow
        'info' => '94', # bright blue
        'command' => '36', # cyan
      }.freeze

      BEGIN_EXPR = '{{'
      END_EXPR   = '}}'

      SCAN_WIDGET   = %r[@widget/(?<handle>\w+):(?<args>.*?)}}]
      SCAN_FUNCNAME = /\w+:/
      SCAN_GLYPH    = /.}}/
      SCAN_BODY     = %r{
        .*?
        (
          #{BEGIN_EXPR} |
          #{END_EXPR}   |
          \z
        )
      }mx

      DISCARD_BRACES = 0..-3

      # The parser no longer uses these two. They stay defined because they are
      # public, and warn when deprecation warnings are enabled.
      deprecate_constant :SCAN_BODY, :DISCARD_BRACES

      # The parser walks @text by byte offset. String#byteindex searches forward
      # from an offset, and \G pins a pattern to match only at that offset.
      # GLYPH_AT, WIDGET_AT and FUNCNAME_AT are SCAN_GLYPH, SCAN_WIDGET and
      # SCAN_FUNCNAME anchored that way, with named captures.
      DELIMITER   = Regexp.union(BEGIN_EXPR, END_EXPR)
      GLYPH_AT    = /\G(?<handle>.)}}/
      WIDGET_AT   = %r[\G@widget/(?<handle>\w+):(?<args>.*?)}}]
      FUNCNAME_AT = /\G(?<name>\w+):/
      private_constant :DELIMITER, :GLYPH_AT, :WIDGET_AT, :FUNCNAME_AT

      LITERAL_BRACES = Class.new

      #: type stack = Array[String | LITERAL_BRACES]

      class FormatError < StandardError
        #: String
        attr_accessor :input

        #: Integer
        attr_accessor :index

        #: (String message, String input, Integer index) -> void
        def initialize(message, input, index)
          super(message)
          @input = input
          @index = index
        end
      end

      # Initialize a formatter with text.
      #
      # ===== Attributes
      #
      # * +text+ - the text to format
      #
      #: (String text) -> void
      def initialize(text)
        @text = text
        @nodes = [] #: Array[[String, stack]]
      end

      # Format the text using a map.
      #
      # ===== Attributes
      #
      # * +sgr_map+ - the mapping of the formattings. Defaults to +SGR_MAP+
      #
      # ===== Options
      #
      # * +:enable_color+ - enable color output? Default is true unless output is redirected
      #
      #: (?Hash[String, String] sgr_map, ?enable_color: bool) -> String
      def format(sgr_map = SGR_MAP, enable_color: CLI::UI.enable_color?)
        @nodes.replace([])
        stack = parse(@text.frozen? ? @text : @text.dup.freeze)
        prev_fmt = nil #: stack?
        content = @nodes.each_with_object(+'') do |(text, fmt), str|
          if prev_fmt != fmt && enable_color
            text = apply_format(text, fmt, sgr_map)
          end
          str << text
          prev_fmt = fmt
        end

        stack.reject! { |e| e.is_a?(LITERAL_BRACES) }

        return content unless enable_color
        return content if stack == prev_fmt

        last_node = @nodes.last #: as !nil
        unless stack.empty? && (@nodes.empty? || last_node[1].empty?)
          content << apply_format('', stack, sgr_map)
        end
        content
      end

      private

      #: (String text, stack fmt, Hash[String, String] sgr_map) -> String
      def apply_format(text, fmt, sgr_map)
        sgr = fmt.each_with_object(+'0') do |name, str|
          next if name.is_a?(LITERAL_BRACES)

          begin
            str << ';' << sgr_map.fetch(name)
          rescue KeyError
            raise FormatError.new(
              "invalid format specifier: #{name}",
              @text,
              -1,
            )
          end
        end
        CLI::UI::ANSI.sgr(sgr) + text
      end

      # Splits +text+ into nodes at each {{ and }}, and returns the stack of
      # formats still open at the end. Positions are byte offsets into +text+.
      # +text+ is frozen so that String#byteindex doesn't copy it on each match.
      #
      #: (String text) -> stack
      def parse(text)
        stack = [] #: stack
        pos = 0
        while (delimiter = text.byteindex(DELIMITER, pos))
          emit_slice(text, pos, delimiter, stack)
          pos = delimiter + 2
          # {{ and }} differ in their first byte.
          if text.getbyte(delimiter) == END_EXPR.getbyte(0)
            emit(END_EXPR, stack) if stack.pop.is_a?(LITERAL_BRACES)
          elsif text.byteindex(GLYPH_AT, pos)
            match = Regexp.last_match #: as !nil
            pos += match.to_s.bytesize
            emit_glyph(match, pos)
          elsif text.byteindex(WIDGET_AT, pos)
            match = Regexp.last_match #: as !nil
            pos += match.to_s.bytesize
            emit_widget(match, pos, stack)
          elsif text.byteindex(FUNCNAME_AT, pos)
            funcname = Regexp.last_match(:name) #: as !nil
            pos += funcname.bytesize + 1 # skip the ':'
            stack.push(funcname)
          else
            # We read a {{ but it's not apparently Formatter syntax.
            # We could error, but it's nicer to just pass through as text.
            # We do kind of assume that the text will probably have balanced
            # pairs of {{ }} at least.
            emit(BEGIN_EXPR, stack)
            stack.push(LITERAL_BRACES.new)
          end
        end
        emit_slice(text, pos, text.bytesize, stack)
        stack
      end

      # +pos+ is the byte offset just past the glyph's closing }}.
      #
      #: (MatchData match, Integer pos) -> void
      def emit_glyph(match, pos)
        glyph_handle = match[:handle] #: as !nil
        glyph = Glyph.lookup(glyph_handle)
        emit(glyph.char, [glyph.color.name.to_s])
      rescue Glyph::InvalidGlyphHandle
        index = pos - 2 # rewind past '}}'
        raise FormatError.new(
          "invalid glyph handle at index #{index}: '#{glyph_handle}'",
          @text,
          index,
        )
      end

      # +pos+ is the byte offset just past the widget's closing }}.
      #
      #: (MatchData match, Integer pos, stack stack) -> void
      def emit_widget(match, pos, stack)
        widget_handle = match[:handle] #: as !nil
        args = match[:args] #: as !nil
        widget = Widgets.lookup(widget_handle)
        emit(widget.call(args), stack)
      rescue Widgets::InvalidWidgetHandle
        index = pos - 2 # rewind past '}}'
        raise(FormatError.new(
          "invalid widget handle at index #{index}: '#{widget_handle}'",
          @text,
          index,
        ))
      end

      # Emits the bytes of +text+ from +from+ up to, but not including, +to+.
      #
      #: (String text, Integer from, Integer to, stack stack) -> void
      def emit_slice(text, from, to, stack)
        return if from == to

        slice = text.byteslice(from, to - from) #: as !nil
        emit(slice, stack)
      end

      #: (String text, stack stack) -> void
      def emit(text, stack)
        return if text.empty?

        @nodes << [text, stack.reject { |n| n.is_a?(LITERAL_BRACES) }]
      end
    end
  end
end
