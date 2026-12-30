# frozen_string_literal: true

require "test_helper"

class TerminalKeyboardTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)

  data("nothing" => ["", 0],
       "a push" => ["\e[>5u", 5],
       "a push without flags" => ["\e[>5u\e[>u", 0],
       "unknown bits" => ["\e[>65535u", 31],
       "a pop" => ["\e[>1u\e[>3u\e[<u", 1],
       "a pop of several" => ["\e[>1u\e[>3u\e[>7u\e[<2u", 1],
       "a pop of too many" => ["\e[>1u\e[>3u\e[<9u", 0],
       "a set on an empty stack" => ["\e[=5u", 5],
       "a set that replaces" => ["\e[>3u\e[=5;1u", 5],
       "a set that adds" => ["\e[>3u\e[=5;2u", 7],
       "a set that removes" => ["\e[>7u\e[=5;3u", 2],
       "a set in an unknown way" => ["\e[>3u\e[=5;4u", 3],
       "a set below the top" => ["\e[>3u\e[=5u\e[>1u\e[<u", 5],
       "a full reset" => ["\e[>3u\ec", 0])
  test "keyboard flags after" do |(input, expected)|
    feed(input)
    assert_equal expected, @terminal.keyboard_flags
  end

  test "tells the keyboard flags, also when the sequences arrive in pieces" do
    "\e[?u\e[>13u\e[?u".each_char { |char| feed(char) }
    assert_equal "\e[?0u\e[?13u", @replies
  end

  test "each screen has its own keyboard flags" do
    feed("\e[>1u\e[?1049h")
    assert_equal 0, @terminal.keyboard_flags
    feed("\e[>8u\e[?1049l")
    assert_equal 1, @terminal.keyboard_flags
    feed("\e[?1049h")
    assert_equal 8, @terminal.keyboard_flags
  end

  test "drops the oldest keyboard flags of a full stack" do
    limit = Obentou::Terminal::Keyboard::STACK_LIMIT
    feed("\e[>1u#{"\e[>2u" * limit}\e[<#{limit - 1}u")
    assert_equal 2, @terminal.keyboard_flags
    feed("\e[<u")
    assert_equal 0, @terminal.keyboard_flags
  end

  test "CSI u without a prefix restores the cursor" do
    feed("ab\e[s\e[3;3H\e[u")
    assert_equal [2, 0], cursor(@terminal)
  end

  data("nothing" => ["", 0], "level 1" => ["\e[>4;1m", 1], "level 2" => ["\e[>4;2m", 2],
       "level 0" => ["\e[>4;2m\e[>4;0m", 0],
       "an unknown level" => ["\e[>4;1m\e[>4;9m", 1], "no level" => ["\e[>4;2m\e[>4m", 0],
       "no parameters" => ["\e[>4;2m\e[>m", 0], "the end of it" => ["\e[>4;2m\e[>4n", 0],
       "other resources" => ["\e[>4;2m\e[>0;1m\e[>1m\e[>2;3m\e[>1n\e[>n", 2],
       "the other screen" => ["\e[>4;2m\e[?1049h", 2], "kitty flags" => ["\e[>4;2m\e[>1u\e[<u", 2],
       "a style" => ["\e[>4;2m\e[m", 2], "a soft reset" => ["\e[>4;2m\e[!p", 0], "a full reset" => ["\e[>4;2m\ec", 0])
  test "how other keys are modified after" do |(input, expected)|
    feed(input)
    assert_equal expected, @terminal.modify_other_keys
    assert_equal 0, @terminal.keyboard_flags
    input.each_char { |char| feed(char) }
    assert_equal expected, @terminal.modify_other_keys
  end

  test "the sequences for other keys are not taken for a style" do
    feed("\e[>4;1m\e[>4m\e[>1m\e[?4ma")
    assert_same Obentou::Style::DEFAULT, style_at(@terminal, 0, 0)
  end

  test "tells how other keys are modified" do
    feed("\e[?4m\e[>4;2m\e[?4m\e[?1m\e[?m")
    assert_equal "\e[>4;0m\e[>4;2m", @replies
  end

  test "text of an earlier terminal does not change the keys" do
    @terminal.restore("\e[>4;2ma", "\e[>4;2mb")
    assert_equal 0, @terminal.modify_other_keys
  end
end
