# frozen_string_literal: true

require "test_helper"

# A program can send ESC c thousands of times, so it only replaces the screens
# that differ from new ones. Nobody may notice that.
class TerminalFullResetTest < Test::Unit::TestCase
  include TerminalHelpers

  ITERM_PARTS = [
    "MultipartFile=inline=1", "FilePart=#{[Obentou::Graphics::Png.encode(1, 1, "\xFF" * 4)].pack("m0")}", "FileEnd"
  ].map { |command| "\e]1337;#{command}\a" }.freeze

  setup { @terminal = build_terminal(history_limit: 5) }

  def feed(text) = @terminal.feed(text)
  def screen = @terminal.screen

  # Shows the alternate screen too.
  def screens
    primary = screen
    feed("\e[?47h")
    [primary, screen]
  end

  def state(screen)
    lines = screen.lines.map { |line| [line.chars, line.styles, line.wrapped, line.gap?] }
    [screen.position, screen.saved_position, screen.base, screen.top, screen.bottom, screen.scroll_offset,
     screen.autowrap, screen.history, screen.placements, screen.commands, screen.last_command, lines]
  end

  test "keeps a screen that is like a new one" do
    feed("x\ec")
    primary = screen
    feed("\ec\e[31m\e[?1h\ec")
    assert_same primary, screen
  end

  test "keeps an alternate screen that nothing was written on" do
    alternate = screens.last
    feed("\e[?47labc\r\n\ecx\ec")
    assert_same alternate, screens.last
  end

  data(
    "text" => "x", "a wide character" => "弁", "repeated wide characters" => "弁\e[3b\e[H", "a mark" => "\u0301",
    "text that is gone" => "x\e[H\e[2J", "the cursor" => "\e[2;2H", "a tab" => "\t", "a pending wrap" => "0123456789",
    "a wrapped line" => "0123456789x\e[H", "a line feed" => "\n", "the history" => "a\r\n\n\n\n\n\e[H",
    "the history that is gone" => "a\r\n\n\n\n\n\e[H\e[3J", "a colored row" => "\e[41m\e[K",
    "colored rows" => "\e[41m\e[T", "deleted lines" => "\e[41m\e[M", "inserted characters" => "\e[41m\e[@",
    "deleted characters" => "\e[41m\e[P", "a scroll region" => "\e[2;3r", "a saved cursor" => "\e[2;2H\e7\e[H",
    "automatic wrapping" => "\e[?7l", "the alignment test" => "\e#8", "a prompt" => "\e]133;A\a",
    "a command" => "\e]133;A\a\e]133;B\als\r\n\e]133;C\a\e]133;D\a",
    "a command without an output" => "\e]133;A\a\e]133;B\a\r\n\e]133;D\a",
    "a kitty image" => "\e_Ga=T,f=32,s=1,v=1,C=1,q=2;AAAAAA==\e\\",
    "a sixel" => "\ePq~\e\\\e[H", "the alternate screen" => "\e[?1049h",
    "text on the alternate screen" => "\e[?1049hx\e[?1049l", "a style" => "\e[31m", "a mode" => "\e[4h"
  )
  test "leaves screens like new ones after" do |text|
    ["", "\ec"].each do |before|
      @terminal = build_terminal(history_limit: 5)
      expected = screens.map { |screen| state(screen) }
      @terminal = build_terminal(history_limit: 5)
      feed("#{before}#{text}\ec")
      assert_equal(expected, screens.map { |screen| state(screen) })
    end
  end

  test "leaves screens like new ones after another size" do
    @terminal.resize(7, 3)
    feed("\ec")
    resized = screens.map { |screen| state(screen) }
    @terminal = build_terminal(cols: 7, rows: 3)
    assert_equal screens.map { |screen| state(screen) }, resized
  end

  # -- The command that runs --------------------------------------------------

  PROMPT = "\e]133;A\a$ \e]133;B\a"
  RUNNING = "#{PROMPT}tsc\r\n\e]133;C\aold\r\n".freeze

  def finished = @events.filter_map { |name, command| command if name == :command_finished }
  def texts(command) = [@terminal.text_of(command), @terminal.output_of(command)]

  data("the primary screen" => "\ec", "the alternate screen" => "\e[?1049hx\ec",
       "a scrolled screen" => "#{"\n" * 20}\ec",
       "an erased screen" => "\e[H\e[2J\ec", "another reset" => "\ecx\ec\ec")
  test "a command goes on after a reset of" do |reset|
    input = "#{RUNNING}#{reset}new text\r\n\e]133;D;1\a#{PROMPT}"
    [[input], input.chars].each do |chunks|
      now = 1.0
      @terminal = build_terminal(cols: 40, rows: 5, clock: -> { now += 1 })
      chunks.each { |chunk| feed(chunk) }
      command = finished.first
      assert_equal [1, 1, true], [finished.size, command.exit_status, command.failed?]
      assert_operator command.duration, :>, 0
      assert_equal [nil, nil], texts(command)
    end
  end

  test "the output of a command that has reset the screen begins there" do
    feed("#{RUNNING}\ecnew text\r\n\e]133;D;1\a")
    command = finished.first
    assert_equal [nil, "new text"], texts(command)
    assert_equal [true, true], [command.input_cut?, command.output_cut?]
    assert_equal [[0, 0], [1, 0]], [command.output, command.finish]
    assert_same command, @terminal.last_command
    assert_equal [command], @terminal.commands
    assert_empty screen.commands
  end

  test "a command that writes nothing after a reset has no output" do
    feed("#{RUNNING}\ec")
    assert_equal [nil, nil], texts(@terminal.last_command)
    feed("\e]133;D;0\a")
    assert_equal [nil, nil], texts(finished.first)
  end

  test "a command that has reset the screen has no prompt any more" do
    ["\e[2T\e[2;1H\e[M", "\e[H\e[2J", "\n" * 9, "\e[H\e[L", "\e[2;3r\e[3;1H\n\n\e[r", "\e#8"].each do |change|
      @terminal = build_terminal(history_limit: 5)
      feed("#{"\r\n" * 9}#{RUNNING}\ec#{change}")
      command = @terminal.last_command
      [[4, 2], [20, 6], [10, 4]].each do |size|
        @terminal.resize(*size)
        assert_empty screen.commands
      end
      feed("\e[3J\e[H\e[J\e]133;D\a#{PROMPT}")
      assert_false screen.commands.include?(command)
      assert_equal [nil, nil], texts(command)
    end
  end

  data("one that has finished" => "\e]133;D\a", "a prompt" => PROMPT, "a prompt with a text" => "#{PROMPT}ls",
       "a prompt without a mark of its end" => "\e]133;A\a")
  test "a full reset forgets" do |input|
    feed("#{RUNNING}#{input}\ec")
    assert_nil @terminal.last_command
    @events.clear
    feed("\e]133;D;1\a")
    assert_empty @events
  end

  # The usual case is a file that is shown with cat.
  test "keeps a screen that is like a new one while a command runs" do
    feed("#{RUNNING}\ec")
    primary = screen
    command = @terminal.last_command
    feed("\ec\e[31m\ec")
    assert_same primary, screen
    assert_same command, @terminal.last_command
    feed("\e]133;D\a\ec")
    assert_nil @terminal.last_command
  end

  # --------------------------------------------------------------------------

  test "ends the selection on an empty screen" do
    selection = Obentou::Input::Selection.new(screen, 0, 0, mode: :line)
    selection.follow
    feed("\ec")
    assert_false selection.on?(screen)
  end

  test "ends the file that the program sends in parts to an empty screen" do
    feed("#{ITERM_PARTS.first(2).join}\ec#{ITERM_PARTS.last}")
    assert_empty screen.placements
  end

  test "in a text also resets a program that has not changed the screen" do
    feed("\e[31m\e[4h\e[?1h\e[?1s#{ITERM_PARTS.first(2).join}")
    @terminal.display("\ec")
    feed("\e[?1r#{ITERM_PARTS.last}a\rb")
    assert_empty screen.placements
    assert_false @terminal.mode?(:app_cursor)
    assert_equal "b", screen_text(@terminal)[0]
    assert_equal Obentou::Style::DEFAULT, style_at(@terminal, 0, 0)
  end
end
