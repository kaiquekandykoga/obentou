# frozen_string_literal: true

require "test_helper"

# Shell integration (OSC 133): where commands and their output are.
class TerminalCommandsTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @now = 100.0
    @today = Time.at(1_000)
    @terminal = build
  end

  def build(cols: 10, rows: 6, **) = build_terminal(cols:, rows:, clock: -> { @now }, calendar: -> { @today }, **)
  def feed(text) = @terminal.feed(text)
  def screen = @terminal.screen
  def commands = screen.commands
  def prompt(options = "") = "\e]133;A#{options}\a$ \e]133;B\a"

  def shell(name, output = "out\r\n", status: 0)
    "#{prompt}#{name}\r\n\e]133;C\a#{output}\e]133;D;#{status}\a"
  end

  def event_names = @events.map(&:first)
  def output_of(command) = screen.text_between(command.output, command.finish)
  def input_of(command) = screen.text_between(command.input, command.output)

  # The commands whose prompts are still where they were printed.
  def assert_in_place(names)
    texts = commands.map { |command| screen.text_between(command.prompt, [command.prompt[0], screen.cols]) }
    assert_equal(names.map { |name| "$ #{name}" }, texts)
  end

  test "remembers a command, also when the sequences arrive in pieces" do
    "#{prompt}ls\r\n\e]133;C\e\\".each_char { |char| feed(char) }
    command = @terminal.last_command
    assert_equal [[0, 0], [0, 2], [1, 0], nil], [command.prompt, command.input, command.output, command.finish]
    assert_true command.running?
    assert_equal [command], commands
    @now += 2.5
    "a\r\nb\r\n\e]133;D;3\e\\".each_char { |char| feed(char) }
    assert_equal [[3, 0], 3, 2.5], [command.finish, command.exit_status, command.duration]
    assert_true command.failed?
    assert_equal [[:command_started, command], [:command_finished, command]], @events
    assert_equal %W[ls a\nb], [input_of(command), output_of(command)]
  end

  data("no status" => "D", "an empty one" => "D;", "a word" => "D;x", "an option" => "D;aid=1",
       "a huge one" => "D;#{"9" * 5000}")
  test "a command ends without a status when there is" do |ending|
    feed("#{prompt}\e]133;C\a\e]133;#{ending}\a")
    assert_not_nil @terminal.last_command.finish
    assert_nil @terminal.last_command.exit_status
    assert_equal %i[command_started command_finished], event_names
  end

  test "a status can have options after it" do
    feed("#{prompt}\e]133;C\a\e]133;D;2;aid=1\a")
    assert_equal 2, @terminal.last_command.exit_status
  end

  test "an empty input ends without a status" do
    feed("#{prompt}\r\n\e]133;D;1\a")
    command = @terminal.last_command
    assert_equal [[1, 0], nil, nil], [command.finish, command.exit_status, command.duration]
    assert_false command.at_prompt?
    assert_empty @events
  end

  data("input" => "B", "output" => "C", "end" => "D;0", "nothing" => "", "unknown" => "Z", "lower case" => "a",
       "longer" => "AB", "secondary prompt" => "A;k=s", "secondary prompt with options" => "A;cl=line;k=s")
  test "makes no command from" do |body|
    feed("\e]133;#{body}\a")
    assert_empty commands
    assert_nil @terminal.last_command
    assert_empty @events
  end

  test "a secondary prompt changes nothing" do
    feed("#{prompt}a\r\n\e]133;A;k=s\a> ")
    assert_equal [[0, 0]], commands.map(&:prompt)
    assert_true @terminal.last_command.at_prompt?
  end

  test "repeated marks change nothing" do
    feed("#{prompt}\e]133;B\a \e]133;B\a\r\n\e]133;C\a\r\n\e]133;C\a\e]133;B\a\r\n")
    feed("\e]133;D;1\a\r\n\e]133;D;2\a\e]133;C\a")
    command = @terminal.last_command
    assert_equal [[0, 2], [1, 0], [3, 0], 1], [command.input, command.output, command.finish, command.exit_status]
    assert_equal %i[command_started command_finished], event_names
  end

  data("nothing" => ["", nil], "cl=line" => [";cl=line", :line], "cl=m" => [";cl=m", :line],
       "cl=v" => [";cl=v", :line], "cl=w" => [";cl=w", :line], "cl=x" => [";cl=x", nil],
       "click_events=1" => [";click_events=1", :events], "click_events=0" => [";click_events=0", nil],
       "both" => [";aid=9;click_events=1;cl=line", :events])
  test "the way to move the cursor with a click after" do |(options, expected)|
    feed(prompt(options))
    assert_equal expected, @terminal.last_command.click
  end

  test "a prompt replaces what is at its row or below" do
    feed("#{shell("a")}#{shell("b")}#{prompt}\e[2;1H#{prompt}")
    assert_equal([0, 1], commands.map { |command| command.prompt[0] })
    assert_same commands.last, @terminal.last_command
    assert_operator commands[0].finish <=> commands[1].prompt, :<=, 0
  end

  test "a prompt ends the command before it" do
    feed("#{prompt}zsh\r\n\e]133;C\a#{prompt}")
    assert_equal [false, true], commands.map(&:at_prompt?)
    assert_false commands[0].running?
    assert_nil commands[0].exit_status
    assert_equal [[:command_started, commands[0]]], @events
  end

  test "the alternate screen has no commands" do
    feed("#{prompt}\e[?1049h#{shell("a")}")
    assert_empty commands
    assert_true @terminal.last_command.at_prompt?
    feed("\e[?1049l")
    assert_equal 1, commands.size
  end

  test "text that is only displayed makes no commands" do
    @terminal.display(shell("a"))
    assert_empty commands
    feed(prompt)
    @terminal.display("\e]133;C\a\e]133;D;0\a")
    assert_true @terminal.last_command.at_prompt?
    assert_empty @events
  end

  test "a full reset forgets the commands" do
    feed("#{shell("a")}\ec")
    assert_empty commands
    assert_nil @terminal.last_command
  end

  # -- Beginning ------------------------------------------------------------

  test "tells once that a command has begun, before it ends" do
    seen = []
    @terminal.on_event { |name, command| seen << [name, command, command.output, command.finish] }
    "#{shell("a")}#{prompt}b\r\n\e]133;C\a\e]133;C\a".each_char { |char| feed(char) }
    first, second = commands
    assert_equal [[:command_started, first, [1, 0], nil], [:command_finished, first, [1, 0], [2, 0]],
                  [:command_started, second, [3, 0], nil]], seen
  end

  data("no prompt" => "\e]133;C\a", "no prompt any more" => "\e]133;A\a\e]133;D\a\e]133;C\a",
       "the alternate screen" => "\e]133;A\a\e]133;B\a\e[?1049h\e]133;C\a")
  test "no command begins with" do |input|
    feed(input)
    assert_empty @events
    assert_empty @terminal.commands
  end

  test "a command that is only displayed does not begin" do
    feed(prompt)
    @terminal.display("\e]133;C\a")
    assert_empty @events
    assert_nil @terminal.last_command.started_on
  end

  test "a command knows when and where it began" do
    feed("\e]7;file:///a\a#{prompt}cd /b")
    assert_equal [nil, nil], [@terminal.last_command.cwd, @terminal.last_command.started_on]
    began = nil
    @terminal.on_event { |name, command| began = [command.cwd, command.started_on] if name == :command_started }
    feed("\r\n\e]133;C\a")
    @today += 60
    feed("\e]7;file:///b\a\e]133;C\a\e]133;D;0\a#{prompt}")
    assert_equal ["/a", Time.at(1_000)], began
    assert_equal began, [commands[0].cwd, commands[0].started_on]
    assert_equal 100.0, commands[0].started_at
    feed("\e]133;C\a")
    assert_equal ["/b", Time.at(1_060)], [@terminal.last_command.cwd, @terminal.last_command.started_on]
  end

  test "the date is the one of the computer" do
    terminal = build_terminal
    before = Time.now
    terminal.feed("\e]133;A\a\e]133;C\a")
    assert_true terminal.last_command.started_on.between?(before, Time.now)
  end

  # -- All commands ---------------------------------------------------------

  test "the commands are those that have begun" do
    assert_empty @terminal.commands
    feed("#{shell("a")}#{prompt}\r\n\e]133;D\a#{prompt}b")
    assert_equal [commands[0]], @terminal.commands
    feed("\r\n\e]133;C\a")
    assert_equal [commands[0], commands[2]], @terminal.commands
  end

  test "the commands are those of the primary screen while the alternate one is shown" do
    feed("#{shell("a")}#{prompt}vi\r\n\e]133;C\aout\r\n")
    known = commands.dup
    feed("\e[?1049h\e[Hother text\r\n")
    assert_equal known, @terminal.commands
  end

  test "the commands include the newest one after its prompt has left the history" do
    @terminal = build(history_limit: 2)
    feed("#{shell("a")}#{prompt}b\r\n\e]133;C\a")
    assert_equal commands, @terminal.commands
    feed("x\r\n" * 20)
    assert_equal [@terminal.last_command], @terminal.commands
    feed("\e]133;D\a#{prompt}")
    assert_empty @terminal.commands
  end

  # -- Positions ------------------------------------------------------------

  test "commands stay on their text while the screen scrolls" do
    feed((1..5).map { |n| shell(n) }.join)
    assert_in_place(%w[1 2 3 4 5])
    assert_equal(["out"] * 5, commands.map { |command| output_of(command) })
  end

  test "commands leave with the history" do
    @terminal = build(history_limit: 3)
    feed((1..9).map { |n| shell(n) }.join)
    assert_in_place(%w[6 7 8 9])
    @terminal.history_limit = 1
    assert_in_place(%w[7 8 9])
    feed("\e[3J")
    assert_in_place(%w[8 9])
    feed("x\r\nx\r\n")
    assert_in_place(%w[8 9])
    @terminal.history_limit = 0
    assert_in_place(%w[9])
  end

  test "a command can end after its prompt has left the history" do
    @terminal = build(history_limit: 2)
    feed("#{prompt}a\r\n\e]133;C\a#{"x\r\n" * 20}")
    assert_empty commands
    assert_true @terminal.last_command.running?
    feed("\e]133;D;1\a")
    assert_equal [:command_finished, @terminal.last_command], @events[1]
    assert_equal [20 + 1, 0], @terminal.last_command.finish
    assert_nil output_of(@terminal.last_command)
  end

  data("a region at the top" => ["\e[1;5r\e[5;1H\n\n", %w[1 2 3]],
       "a region that starts lower" => ["\e[3;6r\e[6;1H\n\n", %w[1 3]],
       "a region above" => ["\e[1;2r\e[2;1H\n", %w[1 2 3]],
       "a region that scrolls down" => ["\e[3;6r\e[2T", %w[1 2]],
       "a whole screen that scrolls down" => ["\e[2T", %w[1 2]],
       "a reverse line feed" => ["\e[H\eM", %w[1 2 3]],
       "lines inserted" => ["\e[3;1H\e[L", %w[1 2 3]],
       "lines deleted" => ["\e[2;1H\e[M", %w[1 2 3]],
       "a prompt deleted" => ["\e[3;1H\e[M", %w[1 3]])
  test "commands stay on their text after" do |(input, expected)|
    feed("#{shell(1)}#{shell(2)}#{prompt}3#{input}")
    assert_in_place(expected)
  end

  test "output that is cut begins and ends at what is left of it" do
    feed("#{shell(1, "a\r\nb\r\nc\r\n")}\e[2;1H\e[M")
    assert_equal "b\nc", output_of(commands[0])
    feed("\e[1;3r\e[2;1H\e[L")
    assert_equal "b", output_of(commands[0])
  end

  test "commands stay on their text when lines are rewrapped" do
    feed((1..4).map { |n| shell("#{n}23456789", "0123456789ab\r\n") }.join + prompt)
    [4, 25, 3, 7, 10].each do |cols|
      @terminal.resize(cols, 6)
      inputs = commands.first(4).map { |command| input_of(command) }
      assert_equal((1..4).map { |n| "#{n}23456789" }, inputs)
      assert_equal ["0123456789ab"], commands.first(4).map { |command| output_of(command) }.uniq
      assert_true @terminal.last_command.at_prompt?
      assert_equal @terminal.last_command.input, [screen.base + screen.y, screen.x]
    end
  end

  test "commands below a smaller screen are lost" do
    feed("#{shell(1)}#{prompt}2\e[1;1H")
    @terminal.resize(10, 1)
    assert_in_place(%w[1])
  end

  test "clearing the screen above the prompt keeps its command" do
    feed("#{shell(1)}\e]133;A\adir\r\n$ \e]133;B\ax")
    screen.clear_above_cursor
    command = @terminal.last_command
    assert_equal [command], commands
    assert_equal([[0, 0], [0, 2]], [command.prompt, command.input].map { |row, x| [row - screen.base, x] })
    assert_equal "$ x", screen_text(@terminal)[0]
  end

  test "a prompt in a pending wrap is before the next row" do
    feed("0123456789\e]133;A\a\e]133;B\ax")
    command = @terminal.last_command
    assert_equal "x", screen.text_between(command.input, [1, 1])
  end

  # -- Text -----------------------------------------------------------------

  test "the text between two positions joins wrapped lines" do
    feed("0123456789ab  \r\n\r\n弁弁弁弁a弁x")
    assert_equal "89ab\n\n弁弁弁弁a弁", screen.text_between([0, 8], [4, 2])
    assert_equal "0123456789ab", screen.text_between([0, 0], [2, 0])
  end

  test "there is no text between positions that are gone or in the wrong order" do
    feed("abc")
    assert_equal "", screen.text_between([0, 2], [0, 1])
    assert_equal "abc", screen.text_between([0, 0], [1_000_000_000_000, 0]).rstrip
    [[[-1, 0], [0, 2]], [[99, 0], [100, 2]], [nil, [0, 0]], [[0, 0], nil]].each do |from, to|
      assert_nil screen.text_between(from, to)
    end
  end
end
