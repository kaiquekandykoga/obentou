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
end
