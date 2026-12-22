# frozen_string_literal: true

require "test_helper"

# Where the next character goes, above all while a wrap is pending.
class TerminalCursorTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)

  data("tab" => "\t", "tab sequence" => "\e[2I", "tab without stops" => "\e[3g\t")
  test "a pending wrap survives a" do |tab|
    feed("0123456789#{tab}X")
    assert_equal %w[0123456789 X], screen_text(@terminal).first(2)
  end

  data("inserting blanks" => ["\e[@", "012345678Z"],
       "deleting characters" => ["\e[P", "012345678Z"],
       "erasing characters" => ["\e[X", "012345678Z"],
       "erasing the display" => ["\e[2J", "         Z"])
  test "a pending wrap is cancelled by" do |(edit, expected)|
    feed("0123456789#{edit}Z")
    assert_equal [expected, ""], screen_text(@terminal).first(2)
  end

  data("ESC 8" => "\e8", "CSI u" => "\e[u")
  test "restoring a cursor that was never saved resets what belongs to it" do |restore|
    feed("\e[2;3r\e[?6h\e[31m\e(0\e)0\x0E#{restore}q")
    assert_equal "q", screen_text(@terminal)[0]
    assert_equal Obentou::Style::DEFAULT, style_at(@terminal, 0, 0)
    assert_false @terminal.mode?(:origin)
    feed("\x0Eq")
    assert_equal "qq", screen_text(@terminal)[0]
  end

  test "a mark after a style change belongs to the character in the last column without automatic wrapping" do
    feed("\e[?7l012345678Z\e[1m\u0301")
    assert_equal "012345678Z\u0301", screen_text(@terminal)[0]
  end

  test "a mark after a style change belongs to the wide character in the last columns" do
    feed("\e[?7l01234567弁\e[1m\u0301")
    assert_equal "01234567弁\u0301", screen_text(@terminal)[0]
  end

  data("without automatic wrapping" => "\e[?7l", "with automatic wrapping" => "")
  test "a mark after a cursor movement belongs to the cell before the cursor" do |mode|
    feed("#{mode}0123456789\e[1;10H\u0301")
    assert_equal "012345678\u03019", screen_text(@terminal)[0]
  end

  test "without automatic wrapping, a wide character does not cut the one before it" do
    [["abc弁弁弁弁弁"], "abc弁弁弁弁弁".chars].each do |chunks|
      terminal = build_terminal
      terminal.feed("\e[?7l")
      chunks.each { |chunk| terminal.feed(chunk) }
      assert_equal "abc弁弁弁", screen_text(terminal)[0]
      assert_equal [9, 0], cursor(terminal)
    end
  end

  data("the character before it" => %w[abcdefghi弁 abcdefghi], "the last character" => %w[abcdefghij弁 abcdefghij],
       "another wide character" => %w[弁弁弁弁弁漢 弁弁弁弁弁], "a character after it" => %w[abcdefghi弁x abcdefghix],
       "a mark after it" => %w[abcdefg弁漢́ abcdefg弁])
  test "without automatic wrapping, a wide character that does not fit does not replace" do |(input, expected)|
    [[input], input.chars].each do |chunks|
      terminal = build_terminal
      terminal.feed("\e[?7l")
      chunks.each { |chunk| terminal.feed(chunk) }
      assert_equal expected, screen_text(terminal)[0]
    end
  end

  data("inside the scroll region" => ["\e[1;2r\e[1;1H\e[3e", 3],
       "without a count" => ["\e[2;1H\e[e", 2],
       "past the last row" => ["\e[1;2r\e[9e", 3],
       "in origin mode" => ["\e[2;3r\e[?6h\e[9e", 2],
       "in origin mode by one row" => ["\e[2;4r\e[?6h\e[e", 2])
  test "the relative row ignores the scroll region" do |(input, row)|
    feed(input)
    assert_equal [0, row], cursor(@terminal)
  end

  test "highlight mouse tracking does not scroll" do
    feed("a\e[1;1;1;1;4T")
    assert_equal "a", screen_text(@terminal)[0]
    feed("\e[1T")
    assert_equal ["", "a"], screen_text(@terminal).first(2)
  end
end
