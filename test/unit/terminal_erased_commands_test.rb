# frozen_string_literal: true

require "test_helper"

# What erased rows mean for the commands that were on them.
class TerminalErasedCommandsTest < Test::Unit::TestCase
  include TerminalHelpers

  # Every test runs twice, since positions count from the beginning of the history.
  data(:history, [0, 4], keep: true)

  setup do
    @terminal = build_terminal(cols: 10, rows: 6)
    feed("#{"\n" * (5 + data[:history])}\e[H") if data[:history].positive?
  end

  def feed(text) = @terminal.feed(text)
  def screen = @terminal.screen
  def newest = @terminal.last_command
  def prompt = "\e]133;A\a$ \e]133;B\a"
  def begin_command(name, output = "") = "#{prompt}#{name}\r\n\e]133;C\a#{output}"
  def shell(name, output = "out\r\n") = "#{begin_command(name, output)}\e]133;D;0\a"
  def texts(command) = [@terminal.text_of(command), @terminal.output_of(command)]
  def known = screen.commands.map { |command| texts(command) }

  # The positions of a command, counted from the top of the screen.
  def places(command)
    [command.prompt, command.input, command.output, command.finish].map { |row, x| row && [row - screen.base, x] }
  end

  data(:clear, ["\e[H\e[2J\e[3J", "\e[H\e[2J", "\e[2J\e[H", "\e[H\e[J", "\e[6;10H\e[1J\e[H", "\e#8\e[2J"])
  test "the output of a command goes on after it has cleared the screen" do
    feed("#{shell("one")}#{begin_command("clear;x", "old\r\n")}#{data[:clear]}three\r\nfour\r\n")
    assert_empty screen.commands
    assert_equal [nil, "three\nfour"], texts(newest)
    feed("\e]133;D;1\a\e[J#{shell("a")}")
    assert_equal [%w[a out]], known
  end

  test "an erased prompt is no place to go to" do
    feed("#{shell("one")}#{shell("two")}\e[3;1H\e[J")
    assert_equal [%w[one out]], known
    assert_equal [nil, nil], texts(newest)
  end

  test "a shell at its prompt can erase it" do
    feed("#{shell("one")}#{prompt}ab")
    before = places(newest)
    ["\r\e[J", "\r$ \e[K", "\e[J", "\e[2K", "\e[2J", "\e#8"].each { |input| feed(input) }
    assert_same newest, screen.commands.last
    assert_equal before, places(newest)
  end

  test "clearing the screen at the prompt forgets the commands above it" do
    feed("#{shell("one")}#{prompt}\e[H\e[2J#{prompt}b\r\n\e]133;C\aout\r\n")
    assert_equal [%w[b out]], known
  end

  test "a running command begins its output at the first erased row" do
    feed("#{shell("one")}#{begin_command("x", "a\r\nb\r\n")}\e[4;1H\e[J")
    assert_equal [%w[one out], ["x", ""]], known
    feed("\e[3;1H\e[J")
    assert_equal [%w[one out]], known
    assert_equal [[2, 0], [2, 0], [2, 0], nil], places(newest)
    feed("c\r\n")
    assert_equal [nil, "c"], texts(newest)
  end

  test "an output keeps a beginning above the erased rows" do
    feed("#{begin_command("x", "a\r\nb\r\n")}\e[3;1H\e[J")
    assert_equal [%w[x a]], known
  end

  test "an output keeps a beginning in the history" do
    feed("#{begin_command("x", (1..8).map { |n| "#{n}\r\n" }.join)}\e[H\e[2Jnew")
    assert_equal %W[x 1\n2\n3\nnew], texts(newest)
  end

  test "a line that shows a progress stays the output" do
    feed(begin_command("x"))
    ["\r\e[K", "\e[2K\r", "\r\e[J"].each do |erase|
      feed("#{erase}10%")
      assert_equal [%w[x 10%]], known
      feed(erase)
      assert_equal [["x", ""]], known
      feed("20%")
      assert_equal [%w[x 20%]], known
    end
    feed("\r\n\e]133;D;0\a")
    assert_equal [%w[x 20%]], known
  end

  test "an empty output stays empty" do
    ["\e[K", "\e[J", "\e[2K"].each do |erase|
      feed("#{begin_command("x")}#{erase}")
      assert_equal ["x", ""], texts(newest)
      feed("\e]133;D;0\a#{erase}")
      assert_equal ["x", ""], texts(newest)
    end
    feed("#{begin_command("x")}\e[2J\e[H")
    assert_equal [nil, ""], texts(newest)
  end

  # As zsh does before every prompt.
  test "erasing from the end of an output keeps it" do
    feed("#{shell("a", "")}\e[J#{shell("b")}\e[J")
    assert_equal [["a", ""], %w[b out]], known
    feed("#{prompt}\e[Kc")
    assert_equal [["a", ""], %w[b out], [nil, nil]], known
  end

  test "an erased output does not become the text that comes there" do
    feed("#{shell("a", "1\r\n2\r\n")}\e[2;1H\e[J")
    assert_equal [["a", nil]], known
    assert_equal [[0, 0], [0, 2], [1, 0], [1, 0]], places(newest)
    feed("new\r\ntext\r\n")
    assert_equal [["a", nil]], known
  end

  test "an output ends where the erased rows begin" do
    feed("#{shell("a", "1\r\n2\r\n3\r\n")}\e[3;1H\e[Jnew\r\ntext\r\n")
    assert_equal [%w[a 1]], known
  end

  test "an output is gone when only its first row was erased" do
    feed("#{shell("a", "1\r\n2\r\n3\r\n")}\e[2;1H\e[Knew")
    assert_equal [["a", nil]], known
    feed("\r\e[J")
    assert_equal [["a", nil]], known
  end

  test "an output is cut when its beginning is erased below a prompt in the history" do
    feed("#{shell("a", "1\r\n2\r\n3\r\n4\r\n5\r\n")}\e[H\e[2J\e[Hnew\r\n")
    assert_equal [["a", nil]], known
  end

  test "half of what was typed is not shown after any row of it was erased" do
    feed("#{begin_command("a\r\n> b", "out\r\n")}\e[2;1H\e[K\e[4;1H")
    assert_equal [[nil, "out"]], known
    feed("\e]133;D;0\a#{shell("c")}")
    assert_equal [[nil, "out"], %w[c out]], known
  end

  test "what was typed ends with the row where its output begins" do
    feed("#{prompt}a\r\nb\e]133;C\aout\r\n\e]133;D;0\a\e[2;1H\e[K")
    assert_equal [[nil, nil]], known
  end

  test "erasing a part of a row keeps the commands" do
    feed("#{shell("a")}\e[2;4H\e[K\e[1;1H\e[1K\e[1J\e[3;1H")
    assert_equal [%w[a out]], known
  end

  test "erasing the alternate screen keeps the commands" do
    feed("#{shell("a")}\e[?1049h\e[2J\e[H\e[J\e[?1049l")
    assert_equal [%w[a out]], known
  end
end
