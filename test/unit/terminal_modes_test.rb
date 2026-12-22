# frozen_string_literal: true

require "test_helper"

class TerminalModesTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)

  data(
    "the last one counts" => ["\e[?1003h\e[?1000h", :mouse_click],
    "a more demanding one" => ["\e[?1000h\e[?1003h", :mouse_motion],
    "several at once" => ["\e[?1003;1002;9h", :mouse_press],
    "resetting the last one" => ["\e[?1000h\e[?1003h\e[?1003l", nil],
    "resetting another one" => ["\e[?1002h\e[?1000l", nil]
  )
  test "mouse tracking is one setting" do |(input, expected)|
    feed(input)
    assert_equal expected, @terminal.mouse_tracking
  end

  test "reports only the mouse tracking that is active" do
    feed("\e[?1003h\e[?1000h\e[?1003$p\e[?1000$p")
    assert_equal "\e[?1003;2$y\e[?1000;1$y", @replies
  end

  KEPT = { 9 => :mouse_press, 1000 => :mouse_click, 1002 => :mouse_drag, 1003 => :mouse_motion, 1004 => :focus_events,
           1006 => :mouse_sgr, 1007 => :alternate_scroll, 2004 => :bracketed_paste }.freeze

  data(KEPT.to_h { |code, name| [name.to_s, [code, name]] })
  test "a soft reset keeps" do |(code, name)|
    feed("\e[?#{code}h\e[!p")
    assert_true @terminal.mode?(name)
    feed("\e[?#{code}l\e[!p")
    assert_false @terminal.mode?(name)
    feed("\e[?#{code}h\ec")
    assert_equal Obentou::Terminal::Modes.defaults.include?(name), @terminal.mode?(name)
  end

  test "a soft reset switches the other modes back" do
    feed("\e[?1;6;66h\e[?25l\e[4;20h\e[!p")
    assert_equal([false] * 5, %i[app_cursor origin app_keypad insert newline].map { |name| @terminal.mode?(name) })
    assert_true @terminal.cursor_visible?
  end
end
