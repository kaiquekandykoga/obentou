# frozen_string_literal: true

require "test_helper"
require_relative "controller_fakes"

class PointerTest < Test::Unit::TestCase
  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 4)
    @terminal.set_cell_size(10, 20)
    @app = ControllerFakes::FakeApp.new(@terminal, Obentou::Config.new)
    @input = Obentou::Input::Controller.new(@app)
  end

  test "programs can have the position in pixels, for every movement" do
    @terminal.feed("\e[?1003h\e[?1016h")
    @input.mouse_down(:left, 15.5, 25, 1, 0)
    @input.mouse_move(16, 25, 0)
    @input.mouse_move(16.4, 25, 0)
    @input.mouse_move(17, 25, 0)
    @input.mouse_up(:left, 17, 25, 0)
    @input.wheel(1, 0)
    assert_equal "\e[<0;16;26M\e[<32;17;26M\e[<32;18;26M\e[<0;18;26m\e[<64;18;26M", @app.sent
  end

  test "positions in pixels stay on the screen" do
    @terminal.feed("\e[?1003h\e[?1016h")
    @input.mouse_down(:left, -5, 1000, 1, 0)
    @input.mouse_up(:left, 1000, -5, 0)
    assert_equal "\e[<0;1;80M\e[<0;200;1m", @app.sent
  end

  # Selects the word or the characters between two cells of a row.
  def select(row, from = 0, to = 2)
    @input.mouse_down(:left, (from * 10) + 5, (row * 20) + 5, 1, 0)
    @input.mouse_move((to * 10) + 5, (row * 20) + 5, 0)
  end

  def selected = @input.selection&.text
  def selected_rows = @input.selection&.visible_ranges&.map(&:first)

  data(
    "a row below the region" => [3, "\e[1;3r\e[3;1H\n\n", "ddd", [3]],
    "a row below a region that is scrolled" => [3, "\e[1;3r\e[S", "ddd", [3]],
    "a row of a region that starts lower" => [2, "\e[2;4r\e[S", "ccc", [1]],
    "a row that goes down" => [1, "\e[2;4r\e[2;1H\eM", "bbb", [2]],
    "a row above the region" => [0, "\e[2;4r\e[S", "aaa", [0]],
    "a row that leaves the region" => [1, "\e[2;4r\e[S", nil, nil],
    "a deleted row" => [1, "\e[2;1H\e[M", nil, nil],
    "a row below a deleted one" => [2, "\e[2;1H\e[M", "ccc", [1]],
    "the screen" => [2, "\e[4;1H\n", "ccc", [1]]
  )
  test "a selection stays on its text when a program moves" do |(row, change, text, rows)|
    @terminal.feed("aaa\r\nbbb\r\nccc\r\nddd")
    select(row)
    @input.mouse_up(:left, 25, (row * 20) + 5, 0)
    @terminal.feed(change)
    assert_equal [text, rows], [selected, selected_rows]
  end

  test "a selection of a script stays on its text too" do
    @terminal.feed("aaa\r\nbbb\r\nccc\r\nddd")
    @input.selection = Obentou::Input::Selection.between(@terminal.screen, [2, 0], [3, 2])
    @terminal.feed("\e[2;4r\e[S")
    assert_equal "ccc\ndd", selected
    @terminal.feed("\e[1;2r\e[S")
    assert_nil selected
  end

  # What the button is held for was a selection, and is no click.
  test "nothing happens to a selection that is lost while the button is held" do
    @app.config.copy_on_select(true)
    @terminal.feed("\e]133;A;cl=line\a$ \e]133;B\ahello\r\n\e]133;A;cl=line\a$ \e]133;B\ahello")
    [-> { select(1, 2, 4) }, -> { @input.mouse_down(:left, 25, 25, 1, 0) }].each do |begin_selection|
      begin_selection.call
      @terminal.feed("\e[2;1H\e[M\e]133;A;cl=line\a$ \e]133;B\ahello")
      assert_nil selected
      @input.mouse_move(35, 25, 0)
      @input.wheel(1, 0)
      @input.mouse_up(:left, 35, 25, 0)
      assert_equal [nil, "", []], [selected, @app.sent, @app.api.calls]
    end
  end

  test "only the selection that is there follows the screen" do
    follower = -> { @terminal.screen.instance_variable_get(:@follower) }
    @terminal.feed("aaa bbb")
    first = @terminal.screen
    select(0)
    assert_same @input.selection, follower.call
    @input.selection = nil
    assert_nil follower.call
    select(0)
    @terminal.feed("\e[?1049hccc")
    assert_nil selected
    select(0)
    assert_same @input.selection, follower.call
    assert_nil first.instance_variable_get(:@follower)
    @input.selection = nil
    assert_nil follower.call
  end

  test "a click that moves the cursor of a shell lets the selection go" do
    @terminal.feed("\e]133;A;cl=line\a$ \e]133;B\ahello")
    @input.mouse_down(:left, 35, 5, 1, 0)
    @input.mouse_up(:left, 35, 5, 0)
    assert_not_empty @app.sent
    assert_nil @terminal.screen.instance_variable_get(:@follower)
  end

  test "a movement inside a cell still selects nothing in pixel mode" do
    @terminal.feed("hello\e[?1003h\e[?1016h")
    @input.mouse_down(:left, 5, 5, 1, Obentou::Input::KeyPress::SHIFT)
    @input.mouse_move(7, 7, 0)
    assert_true @input.selection.empty?
  end
end
