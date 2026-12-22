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

  ALTERNATE_MODES = [47, 1047, 1049].freeze

  data(ALTERNATE_MODES.product(ALTERNATE_MODES).to_h { |pair| [pair.join(" and "), pair] })
  test "every mode of the alternate screen tells whether it is shown" do |(on, off)|
    query = ALTERNATE_MODES.map { |code| "\e[?#{code}$p" }.join
    answers = [1, 2].map { |state| ALTERNATE_MODES.map { |code| "\e[?#{code};#{state}$y" }.join }
    feed("\e[?#{on}h#{query}\e[?#{off}l#{query}")
    assert_equal answers.join, @replies
  end

  test "mode 1049 saves the cursor and clears the alternate screen that is already shown" do
    feed("\e[?1049habc\e[31m\e[?1049h")
    assert_equal ["", "", "", ""], screen_text(@terminal)
    assert_equal [3, 0], cursor(@terminal)
    feed("\e[m\e[3;1H\e8x")
    assert_equal "   x", screen_text(@terminal)[0]
    assert_equal 1, style_at(@terminal, 3, 0).fg
  end

  test "mode 1049 restores the cursor of the primary screen that is already shown" do
    feed("ab\e[31m\e7\e[m\e[3;3H\e[?1049lx")
    assert_equal "abx", screen_text(@terminal)[0]
    assert_equal 1, style_at(@terminal, 2, 0).fg
  end

  test "mode 1049 resets a cursor that was never saved" do
    feed("\e[31mab\e[3;3H\e[?1049lx")
    assert_equal "xb", screen_text(@terminal)[0]
    assert_equal Obentou::Style::DEFAULT, style_at(@terminal, 0, 0)
  end

  data("mode 47" => 47, "mode 1047" => 1047)
  test "nothing happens to the screen that is already shown in" do |code|
    feed("ab\e7\e[2;3H\e[?#{code}l")
    assert_equal [2, 1], cursor(@terminal)
    feed("\e[?#{code}hcd\e[?#{code}h")
    assert_equal "  cd", screen_text(@terminal)[1]
    assert_equal [4, 1], cursor(@terminal)
  end
end
