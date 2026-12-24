# frozen_string_literal: true

require "test_helper"
require "stringio"

class RemoteControlCliTest < Test::Unit::TestCase
  # Stands in for the client, which needs a terminal that runs.
  class FakeRemote
    class << self
      attr_accessor :result, :calls
    end

    def initialize(path)
      @path = path
    end

    def call(name, arguments)
      self.class.calls << [@path, name, arguments]
      raise self.class.result if self.class.result.is_a?(Exception)

      self.class.result
    end
  end

  def run_remote(*arguments, result: nil, environment: { "OBENTOU_SOCKET" => "/run/1.sock" }, output: StringIO.new)
    FakeRemote.result = result
    FakeRemote.calls = []
    @output = output
    @errors = StringIO.new
    Obentou::Cli.new(["@", *arguments], output:, errors: @errors, environment:, remote: FakeRemote).run
  end

  data(
    "text" => [["send-text", "git status"], "send-text", { text: "git status" }],
    "text with escapes" => [["send-text", '\e[A\tls\r\n'], "send-text", { text: "\e[A\tls\r\n" }],
    "text with other backslashes" => [["send-text", '\\\\n \d \\'], "send-text", { text: '\\n \d \\' }],
    "text like an option" => [["send-text", "--", "-h"], "send-text", { text: "-h" }],
    "the screen" => [["get-text"], "get-text", {}],
    "the last output" => [["get-text", "--last-output"], "get-text", { source: "last-output" }],
    "the selection" => [["get-text", "--selection"], "get-text", { source: "selection" }],
    "a theme" => [%w[set-theme gruvbox], "set-theme", { name: "gruvbox" }],
    "a size" => [%w[set-font-size 14], "set-font-size", { size: 14 }],
    "a size with a fraction" => [["set-font-size", "13.5"], "set-font-size", { size: 13.5 }],
    "a size with only a fraction" => [["set-font-size", ".5"], "set-font-size", { size: 0.5 }],
    "a size with an exponent" => [%w[set-font-size 1e1], "set-font-size", { size: 10.0 }],
    "a size with a sign" => [["set-font-size", "+3"], "set-font-size", { size: 3 }],
    "a negative size" => [["set-font-size", "--", "-3"], "set-font-size", { size: -3 }],
    "a size with a zero" => [%w[set-font-size 010], "set-font-size", { size: 10 }],
    "a notification" => [["notify", 'a\nb'], "notify", { text: 'a\nb' }],
    "a notification with a title" => [["notify", "done", "--title", "make"], "notify", { text: "done", title: "make" }],
    "clear" => [["clear"], "clear", {}],
    "an absolute file" => [["screenshot", "/tmp/a.png"], "screenshot", { path: "/tmp/a.png" }],
    "a relative file" => [["screenshot", "a.png"], "screenshot", { path: File.join(Dir.pwd, "a.png") }]
  )
  test "@ asks the terminal" do |(words, name, arguments)|
    assert_equal 0, run_remote(*words, result: name == "get-text" ? "" : nil)
    assert_equal [["/run/1.sock", name, arguments]], FakeRemote.calls
    assert_empty @errors.string
    assert_empty @output.string unless name == "get-text"
  end

  data("without a line break" => "rice", "with a line break" => "rice\n")
  test "@ prints a text with a line break at its end" do |text|
    assert_equal 0, run_remote("get-text", result: text)
    assert_equal "rice\n", @output.string
  end

  test "@ prints a command on each line" do
    run_remote("list-commands", result: [{ "text" => "a\nb", "failed" => false }, { "text" => "弁当" }])
    assert_equal %({"text":"a\\nb","failed":false}\n{"text":"弁当"}\n), @output.string
    run_remote("list-commands", result: [])
    assert_empty @output.string
  end

  data(
    "nothing" => [[], "missing argument: COMMAND"],
    "an unknown command" => [["nope"], "invalid argument: nope (known: send-text, get-text, list-commands, " \
                                       "set-theme, set-font-size, notify, clear, screenshot)"],
    "no text" => [["send-text"], "missing argument: TEXT"], "no name" => [["set-theme"], "missing argument: NAME"],
    "two texts" => [%w[send-text git status], "needless argument: status"],
    "a word" => [%w[clear all], "needless argument: all"],
    "an unknown option" => [%w[get-text --all], "invalid option: --all"],
    "the option of another" => [%w[clear --title a], "invalid option: --title"],
    "two sources" => [%w[get-text --last-output --selection], "needless argument: --selection"],
    "a size that is none" => [%w[set-font-size big], "invalid argument: big (not a number)"],
    "a size without an end" => [%w[set-font-size 1e999], "invalid argument: 1e999 (not a number)"],
    "a size in hexadecimal" => [%w[set-font-size 0x10], "invalid argument: 0x10 (not a number)"],
    "a size with an underscore" => [%w[set-font-size 1_0], "invalid argument: 1_0 (not a number)"],
    "a size with a blank" => [["set-font-size", " 13"], "invalid argument:  13 (not a number)"],
    "a size with a line break" => [%W[set-font-size 13\n], "invalid argument: 13\n (not a number)"],
    "no UTF-8" => [["send-text", "caf\xE9"], "invalid argument: caf\xE9 (not UTF-8)"],
    "a title that is no UTF-8" => [["notify", "a", "--title", "\xE9"], "invalid argument: --title \xE9 (not UTF-8)"]
  )
  test "@ explains a wrong command line" do |(words, message)|
    assert_equal 2, run_remote(*words)
    assert_equal "obentou: #{message}\n".b, @errors.string.b
    assert_empty @output.string
    assert_empty FakeRemote.calls
  end

  test "@ reports what the terminal refuses" do
    assert_equal 1, run_remote("set-theme", "x", result: Obentou::Error.new("unknown theme: x"))
    assert_equal "obentou: unknown theme: x\n", @errors.string
    assert_empty @output.string
  end

  data("missing" => {}, "empty" => { "OBENTOU_SOCKET" => "" })
  test "@ only works inside the terminal" do |environment|
    assert_equal 1, run_remote("clear", environment:)
    assert_equal "obentou: @ only works inside obentou: OBENTOU_SOCKET is not set\n", @errors.string
    assert_empty FakeRemote.calls
  end

  data("alone" => ["-h"], "long" => ["--help"], "after a command" => ["send-text", "--help"])
  test "@ has help, which needs no terminal" do |words|
    assert_equal 0, run_remote(*words, environment: {})
    assert_match(/\AUsage: obentou @ COMMAND/, @output.string)
    known = Obentou::RemoteControl::Commands::NAMES
    assert_equal known.sort, @output.string.scan(/^  ([a-z]+(?:-[a-z]+)*) /).flatten.sort
    assert_match(/\\n, \\r, \\t, \\e and \\\\/, @output.string)
    assert_empty FakeRemote.calls
  end

  test "@ ends quietly when the user stops waiting" do
    assert_equal 130, run_remote("clear", result: Interrupt.new)
    assert_empty @output.string + @errors.string
  end

  # As with obentou @ get-text | head -1.
  test "@ ends quietly when nobody reads its output" do
    reading, writing = IO.pipe
    reading.close
    assert_equal 0, run_remote("get-text", result: "rice\n" * 100_000, output: writing)
    assert_empty @errors.string
  ensure
    writing.close
  end
end
