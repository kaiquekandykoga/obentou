# frozen_string_literal: true

require "test_helper"

# Commands in the panes of tmux (OSC 8133), which our shell scripts tell through
# the passthrough of tmux.
class TerminalPaneCommandsTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @now = 10.0
    @today = Time.at(1_000)
    @terminal = build_terminal(clock: -> { @now }, calendar: -> { @today })
  end

  def feed(text) = @terminal.feed(text)
  def commands = @terminal.pane_commands

  data("the primary screen" => "", "the alternate screen" => "\e[?1049h")
  test "remembers a command, also when the sequences arrive in pieces, on" do |mode|
    feed(mode)
    "\e]8133;C;%3;ls%20-l%3B%20%C3%A9;/home/a%20b\e\\".each_char { |char| feed(char) }
    command = commands.first
    assert_equal ["%3", "ls -l; é", "/home/a b", 10.0, @today],
                 [command.pane, command.text, command.cwd, command.started_at, command.started_on]
    assert_equal [true, false, nil, nil, nil],
                 [command.running?, command.failed?, command.duration, command.finished_at, command.exit_status]
    @now += 2.5
    "\e]8133;D;%3;2\a".each_char { |char| feed(char) }
    assert_equal [false, true, 2.5, 12.5, 2],
                 [command.running?, command.failed?, command.duration, command.finished_at, command.exit_status]
    assert_equal [[:command_started, command], [:command_finished, command]], @events
    assert_equal ["ls -l; é", "ls -l; é", nil],
                 [@terminal.text_of(command), @terminal.text_of(command, lines: true), @terminal.output_of(command)]
  end

  test "each pane runs one command" do
    feed("\e]8133;C;%1;a;/\a\e]8133;C;%2;b;/\a\e]8133;C;%1;c;/\a\e]8133;D;%1;0\a\e]8133;C;%1;d;/\a")
    assert_equal([["b", true], ["c", false], ["d", true]], commands.map { |each| [each.text, each.running?] })
  end

  data("no pane" => "C;;ls;/", "a word" => "C;3;ls;/", "a long number" => "C;%1234567890;ls;/", "nothing" => "",
       "an unknown kind" => "A;%1", "an end without a start" => "D;%1;0", "only a kind" => "C",
       "a line break after the pane" => "C;%1\n;ls;/", "more than any command" => "C;%1;#{"a" * 30_000};/")
  test "ignores" do |body|
    feed("\e]8133;#{body}\a")
    assert_empty commands
    assert_empty @events
  end

  data("invalid UTF-8" => "%FF", "a broken encoding" => "%4", "nothing" => "", "too much" => "a" * 4097)
  test "a command is known without its text and directory when they are" do |text|
    feed("\e]8133;C;%1;#{text};#{text}\a")
    assert_equal([[nil, nil]], commands.map { |command| [command.text, command.cwd] })
  end

  test "a text has no control characters" do
    feed("\e]8133;C;%1;%20a%0A%09b%1B%5B0m%C2%9Bc%0A;/a%0Ab\a")
    assert_equal ["a b [0m c", nil], [commands.first.text, commands.first.cwd]
    feed("\e]8133;C;%1;#{"a" * 4096};/\a")
    assert_equal 4096, commands.first.text.bytesize
  end

  data("no status" => "D;%1", "an empty one" => "D;%1;", "a word" => "D;%1;x", "a huge one" => "D;%1;#{"9" * 99}")
  test "a command ends without a status when there is" do |body|
    feed("\e]8133;C;%1;a;/\a\e]8133;#{body}\a")
    assert_equal [false, nil, false],
                 [commands.first.running?, commands.first.exit_status, commands.first.failed?]
  end

  test "keeps the newest ones" do
    150.times { |index| feed("\e]8133;C;%#{index};#{index};/\a") }
    assert_equal ("50".."149").to_a, commands.map(&:text)
  end

  test "a full reset forgets them" do
    feed("\e]8133;C;%1;a;/\a\ec\e]8133;D;%1;0\a")
    assert_empty commands
    assert_equal [:command_started], @events.map(&:first)
  end

  test "only the program counts, and not text that a script shows" do
    @terminal.display("\e]8133;C;%1;a;/\a")
    assert_empty commands
  end

  test "commands of the shell on the primary screen are others" do
    feed("\e]133;A\a$ \e]133;B\als\r\n\e]133;C\aout\r\n\e]8133;C;%1;a;/\a")
    assert_equal "ls", @terminal.text_of(@terminal.last_command)
    assert_equal 1, @terminal.commands.size
    assert_equal 1, commands.size
  end

  test "who asks for the commands cannot change them" do
    feed("\e]8133;C;%1;a;/\a")
    commands.clear
    assert_equal 1, commands.size
  end
end
