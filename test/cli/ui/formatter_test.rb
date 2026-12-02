# frozen_string_literal: true

require 'test_helper'

module CLI
  module UI
    class FormatterTest < Minitest::Test
      def test_format
        input = 'a{{blue:b {{*}}{{bold:c {{red:d}}}}{{bold: e}}}} f'
        expected = "\e[0ma\e[0;94mb \e[0;33m⭑\e[0;94;1mc \e[0;94;1;31md\e[0;94;1m e\e[0m f"
        actual = CLI::UI::Formatter.new(input).format
        assert_equal(expected, actual)
      end

      def test_format_widget
        input = 'a{{@widget/status:0:0:0:0}}b'
        expected = "a\e[0m\e[1m∅\e[0mb"
        actual = CLI::UI::Formatter.new(input).format(enable_color: false)
        assert_equal(expected, actual)
      end

      def test_format_no_color
        input = 'a{{blue:b {{*}}{{bold:c {{red:d}}}}{{bold: e}}}} f {{bold:'
        expected = 'ab ⭑c d e f '
        actual = CLI::UI::Formatter.new(input).format(enable_color: false)
        assert_equal(expected, actual)
      end

      def test_format_trailing
        input = 'a{{bold:a {{blue:'
        expected = "\e[0ma\e[0;1ma \e[0;1;94m"
        actual = CLI::UI::Formatter.new(input).format
        assert_equal(expected, actual)
      end

      def test_invalid_funcname
        input = '{{nope:text}}'
        ex = assert_raises(CLI::UI::Formatter::FormatError) do
          CLI::UI::Formatter.new(input).format
        end
        expected = 'invalid format specifier: nope'
        assert_equal(input, ex.input)
        assert_equal(-1, ex.index)
        assert_equal(expected, ex.message)
      end

      def test_invalid_glyph
        input = '{{&}}'
        ex = assert_raises(CLI::UI::Formatter::FormatError) do
          CLI::UI::Formatter.new(input).format
        end
        expected = "invalid glyph handle at index 3: '&'"
        assert_equal(input, ex.input)
        assert_equal(3, ex.index)
        assert_equal(expected, ex.message)
      end

      def test_mixed_non_syntax
        input = '{{bold:{{foo {{green:bar}} }}}}'
        expected = "\e[0;1m{{foo \e[0;1;32mbar\e[0;1m }}\e[0m"
        actual = CLI::UI::Formatter.new(input).format
        assert_equal(expected, actual)
      end

      def test_incomplete_non_syntax
        input = '{{foo'
        expected = "\e[0m{{foo"
        actual = CLI::UI::Formatter.new(input).format
        assert_equal(expected, actual)
      end

      def test_reset_after_glyph
        input = '{{*}} foobar'
        expected = "\e[0;33m⭑\e[0m foobar"

        actual = CLI::UI::Formatter.new(input).format
        assert_equal(expected, actual)
      end

      def test_formatter_with_all_colors
        CLI::UI::Color.available.each do |color_name|
          input = "test {{#{color_name}:this is #{color_name} text}}"
          color = CLI::UI::Color.lookup(color_name)
          expected = "\e[0mtest \e[0;#{color.sgr}mthis is #{color_name} text\e[0m"

          actual = CLI::UI::Formatter.new(input).format
          assert_equal(expected, actual, "Color #{color_name} did not format correctly")
        end
      end

      def test_unmatched_closing_braces_are_dropped
        input = 'a}}b{{bold:c}}}}d'
        assert_equal("\e[0mab\e[0;1mc\e[0md", CLI::UI::Formatter.new(input).format)
        assert_equal('abcd', CLI::UI::Formatter.new(input).format(enable_color: false))
      end

      def test_literal_braces_around_expression
        input = '{{{{bold:a}}}}'
        assert_equal("\e[0m{{\e[0;1ma\e[0m}}", CLI::UI::Formatter.new(input).format)
        assert_equal('{{a}}', CLI::UI::Formatter.new(input).format(enable_color: false))
      end

      def test_newlines
        assert_equal("\e[0m{{\n}}", CLI::UI::Formatter.new("{{\n}}").format)
        assert_equal("\e[0;1ma\nb\e[0m", CLI::UI::Formatter.new("{{bold:a\nb}}").format)
      end

      def test_empty_expression
        assert_equal("\e[0mx", CLI::UI::Formatter.new('{{bold:}}x').format)
        assert_equal("\e[0;31;94;32mx\e[0m", CLI::UI::Formatter.new('{{red:{{blue:{{green:x}}}}}}').format)
      end

      def test_multibyte_text
        input = '{{bold:日本語 {{red:é}} 🎉}}'
        expected = "\e[0;1m日本語 \e[0;1;31mé\e[0;1m 🎉\e[0m"
        assert_equal(expected, CLI::UI::Formatter.new(input).format)
        assert_equal('日本語 é 🎉', CLI::UI::Formatter.new(input).format(enable_color: false))
      end

      def test_error_index_is_a_byte_offset
        ex = assert_raises(CLI::UI::Formatter::FormatError) do
          CLI::UI::Formatter.new('é{{&}}').format
        end
        assert_equal(5, ex.index)
        assert_equal("invalid glyph handle at index 5: '&'", ex.message)

        ex = assert_raises(CLI::UI::Formatter::FormatError) do
          CLI::UI::Formatter.new('{{é}}').format
        end
        assert_equal(4, ex.index)
        assert_equal("invalid glyph handle at index 4: 'é'", ex.message)
      end

      def test_invalid_widget
        ex = assert_raises(CLI::UI::Formatter::FormatError) do
          CLI::UI::Formatter.new('日本{{@widget/nope:1}}').format
        end
        assert_equal(22, ex.index)
        assert_equal("invalid widget handle at index 22: 'nope'", ex.message)
      end

      def test_shift_jis_trail_byte_is_not_a_brace
        # In Shift_JIS, the second byte of "\x83\x7D" is the same byte as '}'.
        input = "\x83\x7D}}{{bold:a}}".b.force_encoding(Encoding::Shift_JIS)
        expected = "\e[0m\x83\x7D\e[0;1ma\e[0m".b.force_encoding(Encoding::Shift_JIS)
        assert_equal(expected, CLI::UI::Formatter.new(input).format)
      end
    end
  end
end
