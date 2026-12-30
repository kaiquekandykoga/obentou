# frozen_string_literal: true

require "test_helper"

class RemoteControlCommandsTest < Test::Unit::TestCase
  Ran = Struct.new(:text, :output, :exit_status, :failed, :running, :duration, :started_at, :cwd, :pane) do
    alias_method :failed?, :failed
    alias_method :running?, :running
  end

  # Remembers what it was asked to do.
  class FakeApi
    attr_accessor :selection, :commands, :problem
    attr_reader :calls

    def initialize
      @calls = []
      @commands = []
    end

    def text = "the screen"

    %i[send_text theme= font_size= notify clear screenshot].each do |name|
      define_method(name) do |*arguments, **options|
        raise @problem if @problem

        @calls << [name, *arguments, *([options] unless options.empty?)]
        :something
      end
    end
  end

  setup { @api = FakeApi.new }

  def run_command(name, arguments = {}) = Obentou::RemoteControl::Commands.run(@api, name, arguments)

  def message_of(name, arguments = {})
    assert_raise(Obentou::Error) { run_command(name, arguments) }.message
  end

  data(
    "send-text" => [{ "text" => "ls\n" }, [:send_text, "ls\n"]],
    "set-theme" => [{ "name" => "gruvbox" }, [:theme=, "gruvbox"]],
    "set-font-size" => [{ "size" => 13.5 }, [:font_size=, 13.5]],
    "notify" => [{ "text" => "done", "title" => "make" }, [:notify, "done", { title: "make" }]],
    "clear" => [{}, [:clear]],
    "screenshot" => [{ "path" => "/tmp/a.png" }, [:screenshot, "/tmp/a.png"]]
  )
  test "does what the command says and has no result" do |(arguments, call)|
    assert_nil run_command(data_label, arguments)
    assert_equal [call], @api.calls
  end

  test "a notification without a title has the usual one" do
    run_command("notify", { "text" => "done" })
    assert_equal [[:notify, "done"]], @api.calls
  end

  test "reads the screen" do
    assert_equal "the screen", run_command("get-text")
    assert_equal "the screen", run_command("get-text", { "source" => "screen" })
  end

  test "reads the selection" do
    @api.selection = "rice"
    assert_equal "rice", run_command("get-text", { "source" => "selection" })
    @api.selection = nil
    assert_equal "nothing is selected", message_of("get-text", { "source" => "selection" })
  end

  # From the shell, the command that runs is the one that asks.
  test "reads the output of the last command that has ended" do
    @api.commands = [Ran.new(output: "old"), Ran.new(output: "new\n"), Ran.new(output: "part", running: true)]
    assert_equal "new\n", run_command("get-text", { "source" => "last-output" })
    @api.commands = [Ran.new(output: "")]
    assert_equal "", run_command("get-text", { "source" => "last-output" })
  end

  data("no command" => [], "a command that runs" => [Ran.new(output: "a", running: true)],
       "an output that is lost" => [Ran.new(output: "old"), Ran.new])
  test "says why there is no last output" do |commands|
    @api.commands = commands
    assert_match(/obentou shell-integration/, message_of("get-text", { "source" => "last-output" }))
  end

  test "lists the commands without their output" do
    time = Time.new(2026, 7, 4, 12, 30, 15.25, "+09:00")
    @api.commands = [Ran.new("make", "text", 2, true, false, 1.5, time, "/tmp"),
                     Ran.new("top", nil, nil, false, true, nil, nil, nil, "%3")]
    assert_equal [
      { text: "make", exit_status: 2, running: false, failed: true, duration: 1.5,
        started_at: "2026-07-04T12:30:15+09:00", cwd: "/tmp", pane: nil },
      { text: "top", exit_status: nil, running: true, failed: false, duration: nil, started_at: nil, cwd: nil,
        pane: "%3" }
    ], run_command("list-commands")
  end

  # What came before it is not what the user means.
  test "says that tmux keeps the output of its commands" do
    @api.commands = [Ran.new(output: "old"), Ran.new(pane: "%3")]
    assert_match(/tmux/, message_of("get-text", { "source" => "last-output" }))
  end

  data("unknown" => "nope", "a method" => "instance_eval", "the clipboard" => "paste", "another" => "copy")
  test "names the commands when it does not know one" do |name|
    assert_equal "unknown command: \"#{name}\" (known: get-text, list-commands, send-text, set-theme, " \
                 "set-font-size, notify, clear, screenshot)", message_of(name)
    assert_empty @api.calls
  end

  data(
    "missing" => ["send-text", {}, /send-text needs "text"/],
    "unknown" => ["clear", { "all" => true }, /clear does not know "all"/],
    "without a name" => ["clear", { "" => 1 }, /\Aclear does not know ""\z/],
    "unknown and known" => ["send-text", { "text" => "a", "api" => 1 }, /send-text does not know "api"/],
    "no text" => ["send-text", { "text" => 1 }, /"text" has to be text/],
    "null" => ["notify", { "text" => "a", "title" => nil }, /"title" has to be text/],
    "half a character" => ["send-text", { "text" => "\xED\xA0\x80" }, /"text" has to be text/],
    "a source" => ["get-text", { "source" => "clipboard" }, /"source" has to be screen, last-output or selection/],
    "a size that is text" => ["set-font-size", { "size" => "12" }, /"size" has to be a number/],
    "a size without an end" => ["set-font-size", { "size" => Float::INFINITY }, /"size" has to be a number/],
    "a theme" => ["set-theme", { "name" => ["light"] }, /"name" has to be text/],
    "a relative path" => ["screenshot", { "path" => "a.png" }, /"path" has to be an absolute path/],
    "a path of a user" => ["screenshot", { "path" => "~/a.png" }, /"path" has to be an absolute path/]
  )
  test "explains a mistake in the arguments" do |(name, arguments, message)|
    assert_match message, message_of(name, arguments)
    assert_empty @api.calls
  end

  data(
    "a mistake" => [ArgumentError.new("unknown theme: x"), "unknown theme: x"],
    "one of ours" => [Obentou::Error.new("no window"), "no window"]
  )
  test "an error of the terminal is one for the client" do |(problem, message)|
    @api.problem = problem
    assert_equal message, message_of("clear")
  end

  test "an error of the system does not name the function of Ruby" do
    @api.problem = assert_raise(Errno::ENOENT) { File.read("/nope/a.png") }
    assert_equal "No such file or directory: /nope/a.png", message_of("screenshot", { "path" => "/nope/a.png" })
  end
end
