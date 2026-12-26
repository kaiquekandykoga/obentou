# frozen_string_literal: true

require "remote_control_helpers"

class RemoteControlClientTest < Test::Unit::TestCase
  include RemoteControlHelpers

  test "the client sends a request and returns the result" do
    around do
      start_answering { |request| request.answer([request.command, request.arguments]) }
      assert_equal ["send-text", { "text" => "弁当\n" }],
                   RemoteControl::Client.new(@path).call("send-text", { text: "弁当\n" })
      assert_equal ["clear", {}], RemoteControl::Client.new(@path).call("clear")
    end
  end

  test "the client raises what the terminal refuses" do
    around do
      start_answering { |request| request.refuse("unknown theme: x") }
      message = error_of { RemoteControl::Client.new(@path).call("set-theme", { name: "x" }) }
      assert_equal "unknown theme: x", message
    end
  end

  test "the client moves requests and answers of any size" do
    around do
      start_answering { |request| request.answer(request.arguments["text"] * 10) }
      client = RemoteControl::Client.new(@path)
      assert_equal 9_000_000, client.call("x", { text: "a" * 900_000 }).size
      message = error_of { client.call("x", { text: "a" * (LIMIT * 3) }) }
      assert_equal "a request has at most #{LIMIT} bytes", message
    end
  end

  test "the client hears that there are too many" do
    around do
      start
      Array.new(16) { connect }
      assert_match(/too many/, error_of { RemoteControl::Client.new(@path).call("clear") })
    end
  end

  # macOS can report this, instead of a broken pipe, for a connection that the
  # terminal has just closed.
  test "the client reads the answer of a terminal that hung up before the request" do
    around do
      start
      Array.new(16) { connect }
      client = RemoteControl::Client.new(@path)
      client.define_singleton_method(:connect) do |socket|
        super(socket)
        socket.define_singleton_method(:write_nonblock) do |*, **|
          wait_readable(5)
          raise Errno::ENOTCONN
        end
      end
      message = error_of { client.call("clear") }
      assert_equal "there are too many connections", message
    end
  end

  test "the client gives up without an answer" do
    around do
      start
      assert_match(/does not answer/, error_of { RemoteControl::Client.new(@path, patience: 0.2).call("clear") })
    end
  end

  test "the client says when the terminal ends the connection" do
    around do
      start
      ending = Thread.new do
        take
        @server.close
      end
      assert_match(/has ended the connection/, error_of { RemoteControl::Client.new(@path).call("clear") })
      ending.join
    end
  end

  test "the client explains how to turn remote control on" do
    off = /remote control is off: `config\.remote_control true` in the configuration turns it on/
    assert_match(off, error_of { RemoteControl::Client.new(@path).call("clear") })
    leave_socket(@path)
    assert_match(off, error_of { RemoteControl::Client.new(@path).call("clear") })
  end

  # Linux lets a client wait for its turn, and other systems refuse it.
  test "the client gives up when a terminal does not accept it" do
    around do
      FileUtils.mkdir_p(File.dirname(@path))
      busy = UNIXServer.new(@path).tap { |server| server.listen(1) }
      full = Array.new(10) do
        Socket.new(:UNIX, :STREAM).tap { |socket| socket.connect_nonblock(Socket.sockaddr_un(@path)) }
      rescue SystemCallError
        nil
      end
      message = error_of { RemoteControl::Client.new(@path, patience: 0.2).call("clear") }
      assert_match(Obentou::Platform.current == :linux ? /does not answer/ : /does not answer|is off/, message)
    ensure
      [busy, *full].compact.each(&:close)
    end
  end

  test "the client explains a path that is no socket path" do
    assert_match(/cannot reach the terminal: .*too long/,
                 error_of { RemoteControl::Client.new("/tmp/#{"a" * 200}").call("clear") })
  end

  # A mistake in the configuration would show that it was read.
  test "the program needs neither the configuration nor SDL to control the terminal" do
    around do
      start_answering { |request| request.answer(request.command == "get-text" ? "rice" : [{ text: "弁当" }]) }
      FileUtils.mkdir_p(File.join(@root, "obentou"))
      File.write(File.join(@root, "obentou", "config.rb"), "nope")
      script = <<~'RUBY'
        require "obentou"
        app = Class.new { def initialize(*, **) = abort("this would open a window") }
        status = Obentou::Cli.new(ARGV, app:).run
        loaded = $LOADED_FEATURES.grep(%r{obentou/(app|window|session|native/sdl\w*)\.rb})
        abort "loaded: #{loaded}" if loaded.any?
        exit status
      RUBY
      environment = { "OBENTOU_SOCKET" => @path, "XDG_CONFIG_HOME" => @root }
      output, errors, status = run_script(script, "@", "get-text", environment:)
      assert_equal ["rice\n", "", 0], [output, errors, status.exitstatus]
      output, = run_script(script, "@", "list-commands", environment:)
      assert_equal %({"text":"弁当"}\n), output.force_encoding(Encoding::UTF_8)
    end
  end
end
