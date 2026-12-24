# frozen_string_literal: true

require "test_helper"

# fish 4.1 and 4.2 do not mark where the input begins, but tell the text of a
# command when it begins (OSC 133;C;cmdline_url=...).
class TerminalFoundInputsTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal(cols: 20, rows: 6) }

  def feed(text) = @terminal.feed(text)
  def newest = @terminal.last_command
  def input = newest.input
  def lines = @terminal.text_of(newest, lines: true)
  def encoded(text) = text.b.gsub(%r{[^A-Za-z0-9/._~-]}n) { |byte| format("%%%02X", byte.ord) }
  def prompt(text = "~/tools> ") = "\e]133;A;click_events=1\a\e[32m#{text}\e[m\e[K"
  def begin_command(text) = "\r\n\e[30m\e(B\e[m\e]133;C;cmdline_url=#{encoded(text)}\a"

  # What fish shows for a command, and what it sends when that begins.
  def fish(text, shown: text, prompt: "~/tools> ") = "#{prompt(prompt)}#{shown}#{begin_command(text)}"

  data("a plain command" => ["ls", 9], "one that the prompt contains" => ["tools", 9], "one character" => ["s", 9],
       "blanks" => ["echo  a", 9], "signs" => ["a;b%c", 9], "wide characters" => ["echo 弁", 9],
       "clusters" => ["e\u0301 👨‍👩‍👧", 9], "a command that repeats itself" => ["ls ls", 9])
  test "finds" do |(text, column)|
    fish(text).b.each_char { |byte| feed(byte) }
    assert_equal [[0, column], [1, 0]], [input, newest.output]
    assert_equal text, @terminal.text_of(newest)
    assert_equal [[:command_started, newest]], @events
  end

  test "finds a command when it begins" do
    seen = nil
    @terminal.on_event { |name, command| seen = @terminal.text_of(command) if name == :command_started }
    feed(fish("ls"))
    assert_equal "ls", seen
  end

  test "finds a command below the first line of its prompt" do
    feed(fish("ls", prompt: "ls ~/tools\r\n> "))
    assert_equal [1, 2], input
  end

  test "finds a command beside a prompt at the right" do
    feed("#{prompt("> ")}\e[12C[lsa]\r\e[2Cls#{begin_command("ls")}")
    assert_equal [0, 2], input
  end

  test "finds a command that wraps" do
    text = "echo 0123456弁789 abcdefghij klmnopqrst uv"
    feed(fish(text))
    assert_equal [[0, 9], text], [input, @terminal.text_of(newest)]
  end

  test "finds a command that begins after a wrap" do
    feed(fish("弁 b", prompt: "0123456789 ls 45678"))
    assert_equal [[1, 0], "弁 b"], [input, @terminal.text_of(newest)]
  end

  test "finds a command of several lines" do
    text = "for i in 1 2\n  echo\n\n\techo $i\nend"
    feed(fish(text, shown: "for i in 1 2\r\n#{" " * 9}    echo\r\n\r\n#{" " * 9}    echo $i\r\n#{" " * 9}end"))
    assert_equal [[0, 9], 5], [input, lines.lines.size]
  end

  test "the lines of a command decide between places with the same first line" do
    feed(fish("ls\nb", shown: "ls\r\n  b", prompt: "ls\r\nb\r\n> "))
    assert_equal [2, 2], input
    feed(fish("ls\nb", shown: "ls\r\n  bc\r\n  ls\r\n  c", prompt: "> "))
    assert_equal [newest.prompt[0], 2], input
  end

  test "finds a command below a history" do
    feed("x\r\n" * 9)
    feed(fish("ls"))
    assert_equal [[9, 9], "ls"], [input, @terminal.text_of(newest)]
  end

  test "finds a command whose prompt has left the history" do
    @terminal = build_terminal(cols: 20, rows: 3, history_limit: 1)
    feed(fish("ls", prompt: "1\r\n2\r\n3\r\n4\r\n> "))
    assert_equal [[4, 2], "ls"], [input, @terminal.text_of(newest)]
  end

  data("bad encoding" => "l%", "a cut one" => "l%7", "no digits" => "%zz", "invalid UTF-8" => "%FF%FE",
       "nothing" => "", "blanks" => "%20%0A", "another text" => "make", "a part of a word" => "l",
       "a line too many" => "ls%0Als", "half of a cluster" => "%CC%81", "a null" => "%00",
       "a long text" => "ls#{"%20ls" * 5000}")
  test "finds nothing with" do |url|
    feed("#{prompt}lse\u0301ls\r\n\e]133;C;cmdline_url=#{url}\a")
    assert_nil input
    assert_true newest.running?
    assert_nil @terminal.text_of(newest)
  end

  test "finds nothing when the beginning of the command is gone" do
    @terminal = build_terminal(cols: 20, rows: 3)
    @terminal.history_limit = 0
    text = (1..9).map { |n| "line #{n}" }.join("\n")
    feed(fish(text, shown: text.gsub("\n", "\r\n")))
    assert_nil input
  end

  test "finds nothing behind the cursor" do
    feed("#{prompt}\r\n\r\nls\e[H\e]133;C;cmdline_url=ls\a")
    assert_nil input
  end

  test "a command that the shell has marked ignores the text" do
    feed("#{prompt}\e]133;B\als ls\r\n\e]133;C;cmdline_url=ls\a")
    assert_equal [0, 9], input
    feed("\e]133;C;cmdline_url=ls\a\e]133;D\a\e]133;C;cmdline_url=ls\a")
    assert_equal [0, 9], input
  end

  test "there is nothing to find without a prompt" do
    feed("ls\r\n\e]133;C;cmdline_url=ls\a")
    assert_nil newest
  end

  test "the search ends soon in a long text" do
    @terminal = build_terminal(cols: 200, rows: 100)
    feed("#{prompt("")}#{"a" * 200 * 5000}")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    feed("\e]133;C;cmdline_url=#{"a" * 2000}b\a\e]133;D\a")
    feed("#{prompt("")}#{"a\r\n" * 5000}\e]133;C;cmdline_url=#{"a%0A" * 900}b\a")
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
    assert_nil input
  end
end
