# frozen_string_literal: true

require "test_helper"
require_relative "controller_fakes"

# A click at the prompt of a shell moves its cursor.
class PromptClickTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress
  RIGHT = "\e[C"
  LEFT = "\e[D"

  def prompt(input, options = ";cl=line", cols: 10)
    @terminal = Obentou::Terminal.new(cols:, rows: 5)
    @terminal.set_cell_size(10, 20)
    @terminal.feed("\r\n\e]133;A#{options}\a$ \e]133;B\a#{input}")
    @app = ControllerFakes::FakeApp.new(@terminal, Obentou::Config.new)
    @input = Obentou::Input::Controller.new(@app)
  end

  def click(column, row, clicks: 1, modifiers: 0)
    @app.sent.clear
    @input.mouse_down(:left, (column * 10) + 5, (row * 20) + 5, clicks, modifiers)
    @input.mouse_up(:left, (column * 10) + 5, (row * 20) + 5, modifiers)
    @app.sent
  end

  test "sends the keys of the cursor for the characters in between" do
    prompt("hello")
    assert_equal LEFT * 5, click(2, 1)
    assert_equal LEFT, click(6, 1)
    assert_empty click(7, 1)
    @terminal.feed("\e[2;4H")
    assert_equal RIGHT * 4, click(7, 1)
    @terminal.feed("\e[?1h")
    assert_equal "\eOC", click(4, 1)
    assert_nil @input.selection
  end

  test "counts wide characters and clusters once, over wrapped rows" do
    prompt("a弁e\u0301bcd弁xyz")
    assert_equal [2, 5], [@terminal.screen.y, @terminal.screen.x]
    assert_equal LEFT * 8, click(5, 1)
    [3, 4].each { |column| assert_equal LEFT * 9, click(column, 1) }
    [0, 1].each { |column| assert_equal LEFT * 4, click(column, 2) }
  end

  test "a click outside of the input does nothing" do
    prompt("hello")
    [[1, 1], [8, 1], [3, 0], [3, 2]].each { |column, row| assert_empty click(column, row), [column, row].inspect }
  end

  test "only a plain click at a prompt that wants it moves the cursor" do
    prompt("hello", "")
    assert_empty click(2, 1)
    prompt("hello")
    assert_empty click(2, 1, clicks: 2)
    assert_empty click(2, 1, modifiers: KeyPress::ALT)
    @input.mouse_down(:left, 25, 25, 1, 0)
    @input.mouse_move(45, 25, 0)
    @input.mouse_move(25, 25, 0)
    @input.mouse_up(:left, 25, 25, 0)
    assert_empty @app.sent
    @terminal.feed("\r\n\e]133;C\a")
    assert_empty click(2, 1)
  end

  test "not in the history, and not when the program has the mouse" do
    prompt("hello")
    @terminal.feed("\e[?1000h\e[?1006h")
    assert_equal "\e[<0;3;2M\e[<0;3;2m", click(2, 1)
    @terminal.feed("\e[?1000l\n\n\n\n\e[A\e[A")
    @terminal.screen.scroll_viewport(1)
    assert_empty click(2, 1)
  end

  # As zsh prints it: after the input, with the cursor back at the input.
  test "a prompt at the right is no part of the input" do
    prompt("hello\e[5C\e]133;A;k=r\a[right]\e]133;B\a\e[2;8H", cols: 20)
    assert_equal "$ hello     [right]", @terminal.screen.lines[1].text.rstrip
    [8, 11, 12, 15, 19].each { |column| assert_empty click(column, 1), column }
    assert_equal LEFT * 2, click(5, 1)
    @terminal.feed("\e[2;4H")
    assert_equal RIGHT * 4, click(7, 1)
    assert_empty click(8, 1)
    @terminal.feed("\e[2;11H") # After three typed blanks.
    assert_equal LEFT, click(9, 1)
    assert_empty click(11, 1)
  end

  test "a shell can ask for the click itself" do
    prompt("hello", ";click_events=1")
    assert_equal "\e[<0;4;2M", click(3, 1)
    assert_empty click(0, 1)
  end

  # fish 4.1 and 4.2 do not tell where the input begins.
  test "a shell gets the clicks from its prompt on when the input is unknown" do
    prompt("", "")
    @terminal.feed("\r\n\e]133;A;click_events=1\a> ls")
    assert_equal "\e[<0;1;3M", click(0, 2)
    assert_equal "\e[<0;8;4M", click(7, 3)
    assert_empty click(3, 1)
    @terminal.feed("\r\n\e]133;C\a")
    assert_empty click(3, 2)
    @terminal.feed("\e]133;D\a")
    assert_empty click(3, 2)
    @terminal.feed("\e]133;A;click_events=1\a> \e]133;D\a")
    assert_empty click(3, 3)
  end

  test "the keys of the cursor need to know where the input begins" do
    prompt("")
    @terminal.feed("\r\n\e]133;A;cl=line\a> ls")
    assert_empty click(2, 2)
  end
end
