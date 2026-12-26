# frozen_string_literal: true

require "test_helper"

# Text that scripts show while a program uses the alternate screen. The program does
# not know about the text, so nothing on its screen can change.
class TerminalDisplayBehindProgramTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal(cols: 20, rows: 5) }

  def feed(text) = @terminal.feed(text.b)

  def start_tmux = feed("$ tmux\r\n\e[?1049h\e[H\e[2J$ \e[5;1Hstatus\e[1;3H")

  def leave = feed("\e[?1049l[exited]\r\n")

  # All rows of the screen and its history that have text.
  def all_text
    screen = @terminal.screen
    (screen.history + screen.lines).map { |line| line.text.rstrip }.reject(&:empty?)
  end

  def screen_state
    screen = @terminal.screen
    [screen_text(@terminal), screen.position, screen.saved_position, screen.top, screen.bottom]
  end

  def assert_screen_agrees_with_modes(shown)
    modes = Obentou::Terminal::Modes::ALTERNATE_SCREEN.map { |name| @terminal.mode?(name) }
    assert_equal [shown] * 4, [@terminal.alternate?, *modes]
  end

  test "leaves the screen of the program alone and comes before what follows it" do
    start_tmux
    before = screen_state
    6.times { @terminal.display("tick\r\n") }
    assert_equal before, screen_state
    feed("\e[5;1Hstatus")
    assert_equal ["$", "", "", "", "status"], screen_text(@terminal)
    leave
    assert_equal ["$ tmux", *["tick"] * 6, "[exited]"], all_text
  end

  test "goes on where the last text ended" do
    start_tmux
    @terminal.display("a")
    @terminal.display("b\r\n")
    @terminal.display("c\r\n")
    leave
    assert_equal ["$ tmux", "ab", "c", "[exited]"], all_text
  end

  test "keeps the scroll region of the program" do
    start_tmux
    feed("\e[2;3r\e[3;1Hx")
    before = screen_state
    @terminal.display("a\r\nb\r\n\e[1;2r")
    assert_equal before, screen_state
    feed("\r\ny")
    assert_equal ["$", "x", "y", "", "status"], screen_text(@terminal)
  end

  data("larger" => [30, 8], "smaller" => [9, 3], "narrow" => [5, 5])
  test "shows all texts after a new size that is" do |(cols, rows)|
    start_tmux
    @terminal.display("a\r\n")
    @terminal.resize(cols, rows)
    @terminal.display("b\r\n")
    @terminal.resize(20, 5)
    @terminal.display("c\r\n")
    leave
    assert_equal ["$ tmux", "a", "b", "c", "[exited]"], all_text
  end

  data("the same size" => 20, "half of the width" => 10, "a narrow screen" => 5, "one column less" => 19,
       "a wide screen" => 30)
  test "does not replace the end of a full row with" do |cols|
    row = [*"a".."t"].join
    feed("#{row}\e[?1049h")
    assert_false @terminal.screen.pending_wrap
    @terminal.resize(cols, 5)
    @terminal.display("1")
    @terminal.display("2\r\n")
    leave
    assert_equal "#{row}12[exited]", all_text.join
  end

  test "does not replace the end of a full row when the program does not wrap" do
    row = "x" * 20
    feed("#{row}\e[?1049h\e[?7l")
    2.times { @terminal.display("tick\r\n") }
    assert_false @terminal.mode?(:autowrap)
    leave
    assert_equal [row, "tick", "tick", "[exited]"], all_text
  end

  test "comes before what follows a program that saves the cursor itself" do
    feed("$ less\r\n\e7\e[?47h\e[Htext")
    @terminal.display("tick\r\n")
    feed("\e[?47l\e8$")
    assert_equal ["$ less", "tick", "$"], all_text
  end

  test "does not move another position that the shell has saved" do
    feed("ab\e7cd\e[?47h")
    @terminal.display("tick")
    feed("\e[?47l\e8X")
    assert_equal ["abXdtick"], all_text
  end

  data("a full reset" => ["\ec", false], "leaving" => ["a\e[?1049l", false],
       "leaving with mode 47" => ["\e[?47l", false], "entering" => ["\e[?1049ha", true],
       "entering with mode 47" => ["\e[?47ha", true], "a full reset and entering" => ["\ec\e[?1049h", true],
       "entering and leaving" => ["\e[?1049ha\e[?1049l", false])
  test "shows the screen that the modes tell after" do |(text, shown)|
    start_tmux
    @terminal.display(text)
    assert_screen_agrees_with_modes(shown)
    feed("\e[Hz")
    assert_equal "z", screen_text(@terminal)[0][0]
    feed("\e[?1049l")
    assert_screen_agrees_with_modes(false)
  end

  test "gives the screen of the program back when a callback raises" do
    start_tmux
    before = screen_state
    @terminal.on_event { raise "broken script" }
    assert_raise(RuntimeError) { @terminal.display("tick\r\n\a") }
    assert_equal before, screen_state
    assert_screen_agrees_with_modes(true)
    leave
    assert_equal ["$ tmux", "tick", "[exited]"], all_text
  end

  test "can come from callbacks of the program and of another text" do
    texts = ["one\a\r\n", " two\a", " three"]
    @terminal.on_event { |name| @terminal.display(texts.shift) if name == :bell && texts.any? }
    start_tmux
    feed("a\ab")
    assert_equal ["$ ab", "", "", "", "status"], screen_text(@terminal)
    assert_screen_agrees_with_modes(true)
    leave
    assert_equal ["$ tmux", "one two three", "[exited]"], all_text
  end

  data("full reset" => ["\ec", false], "mode 47" => ["\e[?47h", true], "end of the program" => ["\e[?1049l", false])
  test "shows the right screen when a callback inside the text shows a" do |(text, shown)|
    start_tmux
    @terminal.on_event { |name| @terminal.display(text) if name == :bell }
    @terminal.display("a\ab")
    assert_screen_agrees_with_modes(shown)
  end

  test "shows the right screen when a callback of a full reset changes it" do
    start_tmux
    feed("\e]9;4;1;50\a")
    @terminal.on_event { |name| @terminal.display("\e[?47h") if name == :progress }
    feed("\ec")
    assert_equal @terminal.mode?(:alternate), @terminal.alternate?
  end

  test "the program repeats its last character and gets its marks" do
    start_tmux
    feed("x")
    @terminal.display("yz")
    feed("\e[2b")
    @terminal.display("e")
    feed("\u0301")
    assert_equal "$ xxx\u0301", screen_text(@terminal)[0]
    leave
    assert_equal ["$ tmux", "yze[exited]"], all_text
  end

  test "the program keeps its style and the cursor that it has saved" do
    start_tmux
    feed("\e[31m\e7\e[4;4H\e[32m")
    @terminal.display("\e7\e[33mtick\e8\r\n")
    feed("a\e8b")
    assert_equal ["$ b", "", "", "   a", "status"], screen_text(@terminal)
    assert_equal [1, 2], [style_at(@terminal, 2, 0).fg, style_at(@terminal, 3, 3).fg]
  end

  test "runs a block on the primary screen and returns its value" do
    assert_equal([1, false], @terminal.behind_program { [1, @terminal.alternate?] })
    start_tmux
    assert_equal([2, false], @terminal.behind_program { [2, @terminal.alternate?] })
    assert_true @terminal.alternate?
  end

  test "an image can be shown behind the program" do
    start_tmux
    image = Obentou::Graphics::Image.new(width: 1, height: 1, channels: 4, pixels: "\0" * 4)
    @terminal.behind_program { @terminal.place_image(image, width: 8, height: 32) }
    assert_empty @terminal.screen.placements
    leave
    assert_equal [1, "[exited]"], [@terminal.screen.placements.size, all_text.last.lstrip]
  end
end
