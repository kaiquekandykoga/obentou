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

  # Prompts of a shell that moves its cursor to a click, with a history.
  def show_prompts = @terminal.feed((1..8).map { |line| "\e]133;A;cl=line\a$ \e]133;B\ahello#{line}" }.join("\r\n"))

  test "a click becomes a selection when the view scrolls while the button is held" do
    @app.config.copy_on_select(true)
    show_prompts
    { "one way" => [1], "there and back" => [1, -1] }.each do |name, steps|
      @input.mouse_down(:left, 45, 65, 1, 0)
      steps.each { |step| @input.wheel(step, 0) }
      kept = selected
      @input.mouse_up(:left, 45, 65, 0)
      assert_equal [kept, "", [:copy]], [selected, @app.sent, @app.api.calls], name
      assert_not_empty kept
      @app.api.calls.clear
      @terminal.screen.scroll_viewport(-10)
    end
  end

  test "a click stays one when the wheel scrolls nothing" do
    show_prompts
    @input.mouse_down(:left, 45, 65, 1, 0)
    @input.wheel(-1, 0)
    @input.mouse_up(:left, 45, 65, 0)
    assert_equal [nil, "\e[D" * 4], [selected, @app.sent]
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

# Panes, as tmux draws them, and Alt, which selects a block.
class PointerInPanesTest < Test::Unit::TestCase
  ALT = Obentou::Input::KeyPress::ALT
  SHIFT = Obentou::Input::KeyPress::SHIFT

  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 4)
    @terminal.set_cell_size(10, 20)
    @app = ControllerFakes::FakeApp.new(@terminal, Obentou::Config.new)
    @input = Obentou::Input::Controller.new(@app)
  end

  def show = @terminal.feed((1..4).map { |row| "\e[#{row};1Hleft#{row}    │right#{row}" }.join)

  def drag(from, to, modifiers = 0, clicks: 1)
    @input.mouse_down(:left, (from[0] * 10) + 5, (from[1] * 20) + 5, clicks, modifiers)
    @input.mouse_move((to[0] * 10) + 5, (to[1] * 20) + 5, modifiers)
    @input.mouse_up(:left, (to[0] * 10) + 5, (to[1] * 20) + 5, modifiers)
    @input.selection.text
  end

  test "a selection stays in its pane on the alternate screen only" do
    show
    assert_equal "ght1\nleft2    │ri", drag([12, 0], [11, 1])
    @terminal.feed("\e[?1049h")
    show
    assert_equal "ght1\nri", drag([12, 0], [11, 1])
    assert_equal "left1", drag([2, 0], [2, 0], clicks: 2)
    assert_equal "right2", drag([12, 1], [12, 1], clicks: 3)
  end

  test "a horizontal line of a program does not stop a selection" do
    @terminal.feed("\e[?1049habc\e[2;1H#{"─" * 20}\e[3;1H#{"d" * 20}\e[4;1Hend")
    assert_equal "bc\n#{"─" * 20}\n#{"d" * 20}\nen", drag([1, 0], [1, 3])
    assert_equal "d" * 20, drag([4, 2], [4, 2], clicks: 3)
  end

  data("the primary screen" => "", "the alternate screen" => "\e[?1049h")
  test "Alt selects a block on" do |mode|
    @terminal.feed(mode)
    show
    assert_equal "t1    │ri\nt2    │ri", drag([3, 0], [11, 1], ALT)
    assert_empty @app.sent
  end

  test "Shift is needed too when a program wants the mouse" do
    @terminal.feed("\e[?1049h\e[?1002h\e[?1006h")
    show
    @input.mouse_down(:left, 5, 5, 1, ALT)
    @input.mouse_up(:left, 5, 5, ALT)
    assert_equal ["\e[<8;1;1M\e[<8;1;1m", nil], [@app.sent, @input.selection]
    assert_equal "t1    │ri\nt2    │ri", drag([3, 0], [11, 1], ALT | SHIFT)
    assert_equal "ght1\nri", drag([12, 0], [11, 1], SHIFT)
  end

  test "a click with Alt selects nothing, and does not move the cursor of a shell" do
    @terminal.feed("\e]133;A;cl=line\a$ \e]133;B\ahello")
    [1, 2, 3].each { |clicks| assert_equal "", drag([3, 0], [3, 0], ALT, clicks:) }
    assert_empty @app.sent
  end

  test "opens a link that goes on in the next row of the pane" do
    @terminal.feed("\e[?1049h")
    4.times { |row| @terminal.feed("\e[#{row + 1};10H│") }
    @terminal.feed("\e[2;11Hhttp://a.b\e[3;11H/c d")
    wanted = Obentou::Platform.macos? ? Obentou::Input::KeyPress::SUPER : Obentou::Input::KeyPress::CTRL
    [[12, 1], [10, 2]].each { |x, y| @input.mouse_down(:left, (x * 10) + 5, (y * 20) + 5, 1, wanted) }
    assert_equal ["http://a.b/c"] * 2, @app.api.calls
  end
end

# A wheel that goes to the sides, and one that the system turns there.
class SidewaysWheelTest < Test::Unit::TestCase
  SHIFT = Obentou::Input::KeyPress::SHIFT

  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 4)
    @app = ControllerFakes::FakeApp.new(@terminal, Obentou::Config.new)
    @input = Obentou::Input::Controller.new(@app)
    @terminal.feed((1..30).to_a.join("\r\n"))
  end

  def offset = @terminal.screen.scroll_offset
  def take_sent = @app.sent.dup.tap { @app.sent.clear }

  def on_platform(name)
    platform = Obentou::Platform
    current = platform.current
    platform.instance_variable_set(:@current, name)
    yield
  ensure
    platform.instance_variable_set(:@current, current)
  end

  test "a program that wants the mouse hears of it, a step at a time" do
    @terminal.feed("\e[?1000h\e[?1006h")
    @input.wheel(0.0, 0, 1.0)
    @input.wheel(0.0, 0, -2.0)
    assert_equal "\e[<67;1;1M#{"\e[<66;1;1M" * 2}", take_sent
    @input.wheel(0.0, 0, 0.5)
    assert_empty take_sent
    @input.wheel(0.0, 0, 0.5)
    assert_equal "\e[<67;1;1M", take_sent
    @input.wheel(0.0, 0, 0.75)
    @input.wheel(0.0, 0, -0.5)
    @input.wheel(0.0, 0, -0.5)
    assert_equal "\e[<66;1;1M", take_sent
  end

  test "only the larger distance of an event counts, and each direction has its own rest" do
    @terminal.feed("\e[?1000h\e[?1006h")
    @input.wheel(0.5, 0, 0.25)
    @input.wheel(-0.25, 0, 0.5)
    assert_empty take_sent
    @input.wheel(0.5, 0, -0.25)
    assert_equal "\e[<64;1;1M", take_sent
    @input.wheel(0.25, 0, 0.5)
    assert_equal "\e[<67;1;1M", take_sent
    @input.wheel(1.0, 0, 1.0)
    assert_equal "\e[<64;1;1M", take_sent
  end

  test "it does nothing when no program wants it" do
    { macos: [0], linux: [0, SHIFT] }.each do |platform, states|
      states.each do |modifiers|
        on_platform(platform) { 3.times { @input.wheel(0.0, modifiers, -1.0) } }
        assert_equal [0, ""], [offset, @app.sent], "#{platform} #{modifiers}"
      end
    end
  end

  test "it leaves the rest of the vertical one alone" do
    @input.wheel(0.2, 0)
    @input.wheel(-0.1, 0, -1.0)
    @input.wheel(0.2, 0)
    assert_equal 1, offset
  end

  # There, Shift turns the wheel of a mouse sideways.
  test "on a Mac, the wheel scrolls with Shift too" do
    on_platform(:macos) do
      ["", "\e[?1000h\e[?1006h"].each do |mode|
        @terminal.feed(mode)
        @input.wheel(0.0, SHIFT, -1.0)
        assert_equal 3, offset
        @input.wheel(0.0, SHIFT, 1.0)
        assert_equal [0, ""], [offset, @app.sent]
      end
    end
  end
end
