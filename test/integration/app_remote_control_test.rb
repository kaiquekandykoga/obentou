# frozen_string_literal: true

require "app_helpers"
require "fileutils"
require "json"
require "rbconfig"
require "socket"
require "tmpdir"

# Another program controls the whole application through its socket.
class AppRemoteControlTest < Test::Unit::TestCase
  include AppHelpers
  include DialogHelpers

  RemoteControl = Obentou::RemoteControl
  LIBRARY = File.expand_path("../../lib", __dir__)
  # A mistake must not open a window on the screen of the user.
  GUARD = <<~RUBY
    require "obentou"
    Obentou.send(:remove_const, :App)
    Obentou::App = Class.new { def initialize(*, **) = abort("this would open a window") }
  RUBY

  # Systems allow about 100 bytes for the path of a socket.
  setup do
    @root = Dir.mktmpdir("ob", "/tmp")
    @before = ENV.to_h.slice("XDG_RUNTIME_DIR", RemoteControl::VARIABLE)
    ENV["XDG_RUNTIME_DIR"] = @root
    ENV[RemoteControl::VARIABLE] = "/another/terminal.sock"
    @path = RemoteControl.path
  end

  teardown do
    ["XDG_RUNTIME_DIR", RemoteControl::VARIABLE].each { |name| ENV[name] = @before[name] }
    FileUtils.rm_rf(@root)
  end

  # Runs the application, and the block with a client in another thread. Ends
  # with the block, and returns its value.
  def control(*command, configure: nil, &talk)
    client = nil
    run_app(*command) do |config|
      config.remote_control true
      configure&.call(config)
      config.on(:start) do |terminal|
        client = Thread.new { talk.call(RemoteControl::Client.new(@path, patience: 5)) }
        client.report_on_exception = false
        quit_when(terminal) { !client.alive? }
      end
    end
    assert_not_nil client.join(5), "the client still waits"
    client.value
  ensure
    client&.kill
  end

  # The program needs a moment for its output.
  def wait_for(seconds = 8)
    stop = now + seconds
    until (value = yield)
      flunk "it did not happen" if now > stop
      sleep 0.02
    end
    value
  end

  def error_of(&) = assert_raise(Obentou::Error, &).message
  def mode(path) = format("%o", File.stat(path).mode & 0o777)
  def config_with(enabled) = Obentou::Config.new.tap { |config| config.remote_control(enabled) }

  test "a client types into the program and reads the screen" do
    text = control("/bin/cat") do |client|
      assert_nil client.call("send-text", { text: "lunch\n" })
      wait_for { client.call("get-text").then { |screen| screen if screen.scan("lunch").size == 2 } }
    end
    assert_equal "lunch\nlunch", text.strip
  end

  test "a client reads the last output and the commands" do
    marks = "printf '\\033]133;A\\007$ \\033]133;B\\007make lunch\\n\\033]133;C\\007rice\\nfish\\n\\033]133;D;2\\007'"
    output, commands = control("/bin/sh", "-c", "sleep 0.2; #{marks}; exec cat") do |client|
      assert_match(/no output of a command/, error_of { client.call("get-text", { source: "last-output" }) })
      wait_for { client.call("list-commands").any? { |command| command["exit_status"] } }
      [client.call("get-text", { source: "last-output" }), client.call("list-commands")]
    end
    assert_equal "rice\nfish", output.chomp
    ran = commands.map { |command| command.values_at("text", "exit_status", "failed", "running") }
    assert_equal [["make lunch", 2, true, false]], ran
  end

  test "a mistake of a client changes nothing, and it can go on" do
    message, before, after = control("/bin/cat") do |client|
      message = error_of { client.call("set-theme", { name: "nope" }) }
      before = @app.terminal.palette.background
      client.call("set-theme", { name: "gruvbox" })
      [message, before, @app.terminal.palette.background]
    end
    assert_match(/unknown theme: nope \(known: /, message)
    assert_equal %i[light gruvbox].map { |name| Obentou::Theme.fetch(name).background }, [before, after]
  end

  test "an error of any kind is an answer, and the terminal goes on" do
    message = text = nil
    errors = capture_errors do
      message, text = control("/bin/cat") do |client|
        @app.api.define_singleton_method(:clear) { raise NotImplementedError, "oops" }
        [error_of { client.call("clear") }, client.call("get-text")]
      end
    end
    assert_match(/error in a request: .*oops/, message)
    assert_false message.include?("\n")
    assert_match(/error in a request: .*oops/, errors)
    assert_equal "", text.strip
  end

  test "a client shows a notification" do
    shown = []
    control("/bin/cat") do |client|
      notifier = Object.new
      notifier.define_singleton_method(:notify) { |*arguments| shown << arguments }
      @app.instance_variable_set(:@alerts, Obentou::Alerts.new(@app, notifier:))
      client.call("notify", { text: "is ready", title: "lunch" })
    end
    assert_equal [["lunch", "is ready"]], shown
  end

  test "a client can send many requests at once" do
    answers = control("/bin/cat") do |_|
      UNIXSocket.open(@path) do |socket|
        socket.write(%({"command":"get-text"}\n) * 100)
        Array.new(100) { socket.wait_readable(5) && JSON.parse(socket.gets)["ok"] }
      end
    end
    assert_equal [true], answers.uniq
  end

  # The command runs in the terminal that it controls.
  test "the command line controls the terminal in which it runs" do
    guard = File.join(@root, "guard.rb")
    File.write(guard, GUARD)
    program = [RbConfig.ruby, "-I#{LIBRARY}", "-r#{guard}", File.expand_path("../../bin/obentou", __dir__), "@"]
    text = nil
    run_app("/bin/sh", "-c", '"$@" send-text "lunch\n"; "$@" get-text --nope; exec cat', "sh", *program) do |config|
      config.window(columns: 200, rows: 20)
      config.remote_control true
      config.on(:start) do |terminal|
        quit_when(terminal) { (text = terminal.text).scan("lunch").size == 2 && text.include?("--nope") }
      end
    end
    assert_equal 2, text.scan(/^lunch$/).size
    assert_match(/^obentou: invalid option: --nope/, text)
  end

  data("off" => [false, {}, nil], "on" => [true, {}, nil], "changed" => [true, { "OBENTOU_SOCKET" => "mine" }, "mine"])
  test "programs know where the socket is, or would be:" do |(enabled, variables, expected)|
    text = nil
    run_app("/bin/sh", "-c", 'echo "<$OBENTOU_SOCKET>"') do |config|
      config.remote_control enabled
      config.env variables
      config.on(:exit) { |terminal| text = terminal.text.delete("\n") }
    end
    assert_equal "<#{expected || @path}>", text
  end

  test "only the user can open the socket, which is gone at the end" do
    modes = control("/bin/cat") { [mode(@path), mode(File.dirname(@path))] }
    assert_equal %w[600 700], modes
    assert_empty Dir.children(File.dirname(@path))
  end

  test "the socket is gone when the program cannot start" do
    assert_raise(Obentou::Error) do
      run_app("/nope/program", command_required: true) { |config| config.remote_control true }
    end
    assert_empty Dir.children(File.dirname(@path)) # The directory shows that there was one.
  end

  test "without it there is no socket and no thread, and nothing is loaded" do
    loaded = -> { $LOADED_FEATURES.grep(%r{obentou/remote_control/}) }
    before = loaded.call
    threads = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        threads = Thread.list.map(&:name)
        terminal.quit
      end
    end
    assert_not_include threads, "remote control"
    assert_equal [before, []], [loaded.call, Dir.children(@root)]
  end

  test "a reload turns it off and on, and otherwise keeps the connections" do
    configs = [true, false, false, true].map { |enabled| config_with(enabled) }
    seen = []
    answer = nil
    run_app("/bin/cat", load_config: -> { configs.shift }) do |config|
      config.remote_control true
      config.on(:start) do |terminal|
        client = UNIXSocket.new(@path)
        terminal.reload_config
        client.write(%({"command":"get-text"}\n))
        script(terminal,
               [-> { client.wait_readable(0) }, lambda {
                 answer = JSON.parse(client.gets)
                 3.times do
                   terminal.reload_config
                   seen << File.socket?(@path)
                 end
                 seen << client.gets # The end of the connection.
                 terminal.quit
               }])
      end
    end
    assert_true answer["ok"]
    assert_equal [false, false, true, nil], seen
  end

  test "says that it cannot start, goes on, and tries again with the next configuration" do
    texts = []
    blocked = File.dirname(@path)
    File.write(blocked, "")
    started = nil
    run_app("/bin/cat", load_config: -> { config_with(true) }) do |config|
      config.window(columns: 200, rows: 10)
      config.remote_control true
      config.on(:start) do |terminal|
        texts << terminal.text
        terminal.reload_config
        texts << terminal.text
        File.delete(blocked)
        terminal.reload_config
        started = File.socket?(@path)
        terminal.quit
      end
    end
    assert_equal([1, 2], texts.map { |text| text.scan("obentou: #{blocked} is not a directory").size })
    assert_true started
  end

  # A file that is shown with cat must not control the terminal.
  test "no escape sequence is a request" do
    request = %({"command":"send-text","arguments":{"text":"rm\\n"}})
    kitty = %(@kitty-cmd{"cmd":"send-text","version":[0,26,0],"payload":{"data":"text:rm"}})
    bodies = [request, kitty, "@ send-text rm", "OBENTOU_SOCKET=#{request}"]
    sequences = bodies.flat_map do |body|
      osc = ["1337;#{body}", "1337;RemoteControl=#{body}", "777;#{body}", "777;notify;#{body}", "9;#{body}",
             "99;;#{body}", "52;c;#{[body].pack("m0")}", "133;C;#{body}", body].map { |text| "\e]#{text}\a" }
      osc + ["\eP#{body}\e\\", "\e_#{body}\e\\", "\e^#{body}\e\\", "\eX#{body}\e\\", "#{body}\n"]
    end
    sent = []
    names = control("/bin/cat", configure: ->(config) { config.notifications when: :never }) do |client|
      server = @app.instance_variable_get(:@remote).instance_variable_get(:@server)
      taken = []
      use_clipboard
      server.define_singleton_method(:take) { super().tap { |found| taken << found.command if found } }
      @app.define_singleton_method(:send_bytes) { |bytes| sent << bytes }
      @app.instance_variable_get(:@session).define_singleton_method(:write) { |bytes| sent << bytes }
      queue = sequences.map(&:b)
      @app.instance_variable_get(:@session).define_singleton_method(:take) { queue.shift || super() }
      # The first request wakes the terminal up, and the others follow the output.
      wait_for { client.call("get-text") && queue.empty? }
      client.call("get-text")
      taken
    end
    assert_equal [["get-text"], []], [names.uniq, sent]
  end
end
