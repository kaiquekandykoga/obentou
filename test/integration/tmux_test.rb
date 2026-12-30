# frozen_string_literal: true

require "test_helper"
require "private_tmux"
require "rbconfig"
require "socket"

class TmuxIntegrationTest < Test::Unit::TestCase
  include PrivateTmux

  teardown { stop_tmux }

  data("a name" => "work", "spaces and more" => "a  b|c,d;%0 é", "digits" => "1 2 %3")
  test "finds the client, its session and its pane" do |session|
    tty = start_tmux("new", "-s", session, "/bin/cat")
    client = Obentou::Tmux.client_on(tty)
    assert_equal [tty, session, "%0"], [client.tty, client.session, client.pane]
    # FreeBSD shows a title with the path instead of the arguments.
    assert_include [@socket, ["-S", tmux("display-message", "-p", "\#{socket_path}").chomp]], client.socket_arguments
    assert_equal tmux("list-clients", "-F", "\#{client_pid}").to_i, client.pid
    assert_equal "cat\n", client.run("display-message", "-p", "-t", client.pane, "\#{pane_current_command}")
    tmux("split-window", "/bin/cat")
    assert_equal "%1", Obentou::Tmux.client_on(tty).pane
    assert_nil client.run("no-such-command")
  end

  # Some versions refuse such a name, and others write it in another way.
  test "the name of a session with control characters leads to it" do
    tty = start_tmux
    tmux("rename-session", "a\tb\ec")
    client = Obentou::Tmux.client_on(tty)
    assert_equal tmux("display-message", "-p", "\#{session_name}").chomp, client.session
    assert_not_nil client.run("has-session", "-t", "=#{client.session}")
  end

  test "finds the client of each terminal" do
    first = start_tmux("new", "-s", "one", "/bin/cat")
    second = start_tmux("new", "-s", "two", "/bin/cat")
    assert_equal(%w[one two], [first, second].map { |tty| Obentou::Tmux.client_on(tty).session })
  end

  test "finds a client with a socket of its own" do
    Dir.mktmpdir do |directory|
      tty = start_tmux(socket: ["-S", File.join(directory, "a b")])
      assert_equal @socket, Obentou::Tmux.client_on(tty).socket_arguments
      stop_tmux
    end
  end

  test "a terminal without tmux has no client" do
    session = Obentou::Session.new(command: ["/bin/cat"], cols: 10, rows: 5)
    assert_empty(Obentou::Tmux::Processes.on(session.tty).reject { |_, line| line.include?("cat") })
    assert_nil Obentou::Tmux.client_on(session.tty)
  ensure
    session&.close
  end

  test "the configuration has an effect, and none when it is read again" do
    with_configuration do |path|
      start_tmux(config: path)
      before = options
      assert_match(/^terminal-features\[100\] "?xterm-256color:RGB:.*:progressbar"?$/, before)
      assert_match(/^extended-keys #{keeps_keys? ? "on" : "off"}$/, before)
      ["focus-events on", "allow-passthrough on", "update-environment[100] OBENTOU_SOCKET",
       "terminal-features[0]", "update-environment[0]"].each { |line| assert_include before, line }
      assert_not_nil tmux("source-file", path)
      assert_equal before, options
    end
  end

  test "the check is content with the configuration, and with nothing else" do
    with_configuration do |path|
      start_tmux(config: path)
      keys = keeps_keys? ? "ok" : "optional"
      assert_equal ["ok", keys, "ok", "ok", "ok"], check.map(&:first)
      stop_tmux
      start_tmux
      keys = "check" if keeps_keys?
      assert_equal ["ok", keys, "check", "check", "check"], check.map(&:first)
    end
  end

  # tmux 3.4 and older ask for the keys, but give nothing to a program that did not.
  data("shift+return" => "shift+return", "ctrl+return" => "ctrl+return", "return" => "return")
  test "a key is a return for a program that asked for nothing, with the configuration" do |chord|
    with_configuration do |path|
      start_tmux("new", "stty raw -echo; exec cat -v", config: path)
      terminal = answering_terminal
      # This comes after the request for the keys, if there is one.
      eventually("tmux knows the terminal") do
        terminal.feed(take_shown)
        terminal.mode?(:focus_events)
      end
      assert_equal keeps_keys?, terminal.modify_other_keys.positive?
      type(Obentou::Input::KeyEncoder.for(terminal, Obentou::Config.new)
                                     .encode(Obentou::Input::KeyPress.parse(chord)))
      type(".")
      shown = -> { tmux("capture-pane", "-p").strip }
      eventually("the key arrives") { shown.call.end_with?(".") }
      assert_equal "^M.", shown.call
    end
  end

  test "the condition of the configuration knows the order of the versions" do
    start_tmux
    format = Obentou::Tmux::Configuration::LOSES_KEYS
    answers = %w[3.3a 3.4 next-3.4 3.5 3.5a 3.10 next-3.9 4.0 openbsd-7.8 master].to_h do |version|
      [version, tmux("display-message", "-p", format.sub("\#{version}", version)).chomp]
    end
    assert_equal(%w[3.3a 3.4 next-3.4], answers.select { |_, answer| answer == "1" }.keys)
    assert_equal %w[0 1], answers.values.uniq.sort
  end

  test "finds the socket of the window around the client" do
    Dir.mktmpdir do |directory|
      start_tmux
      path = File.join(directory, "obentou", "#{Process.pid}.sock")
      Dir.mkdir(File.dirname(path))
      environment = { **pane_environment, "XDG_RUNTIME_DIR" => directory, "OBENTOU_SOCKET" => "/nope/1.sock" }
      assert_nil Obentou::Tmux::WindowSocket.path(environment)
      UNIXServer.open(path) { assert_equal path, Obentou::Tmux::WindowSocket.path(environment) }
      other = File.join(directory, "1.sock")
      tmux("set-environment", "-t", "%0", "OBENTOU_SOCKET", other)
      File.unlink(path)
      UNIXServer.open(other) { assert_equal other, Obentou::Tmux::WindowSocket.path(environment) }
    end
  end

  # Without the feature, tmux changes true colors. It has it from COLORTERM since 3.6.
  data("true color" => ["set -s terminal-features[100] xterm-256color:RGB", "truecolor", 256..0xFFFFFF],
       "256 colors" => ["", nil, 16..255])
  test "icat shows an image in a pane" do |(setting, colors, ids)|
    Dir.mktmpdir do |directory|
      icat(directory, "set -g allow-passthrough on\n#{setting}", env: { "COLORTERM" => colors })
      eventually("the image arrives") { @shown.include?("\e_Ga=T,U=1,q=2,f=100,i=") && @shown.include?("m=0;") }
      assert_include ids, @shown[/U=1,q=2,f=100,i=(\d+)/, 1].to_i
      cells = eventually("the text arrives") { placeholders.then { |rows| rows if rows.size == 5 } }
      assert_equal [10], cells.map(&:size).uniq
      assert_equal([[0, 0], [4, 0]], [cells.first, cells.last].map { |row| numbers(row.first).first(2) })
      assert_image_arrives
    end
  end

  test "icat names the setting that is missing" do
    Dir.mktmpdir do |directory|
      icat(directory, "")
      eventually("the message arrives") { tmux("capture-pane", "-pJ").include?("set -gq allow-passthrough on") }
      assert_not_include @shown, "a=T,U=1" # tmux itself can ask for the protocol, with a=q.
    end
  end

  private

  def with_configuration
    Dir.mktmpdir do |directory|
      path = File.join(directory, "tmux.conf")
      File.write(path, Obentou::Tmux::Configuration::TEXT)
      yield path
      stop_tmux
    end
  end

  def keeps_keys?
    version = tmux("display-message", "-p", "\#{version}")[/\d+\.\d+/]
    version.nil? || Gem::Version.new(version) >= Gem::Version.new("3.5")
  end

  def take_shown = @shown.slice!(0..)

  # tmux asks for more when it knows who is there.
  def answering_terminal
    Obentou::Terminal.new(cols: 80, rows: 24).tap { |terminal| terminal.on_reply { |bytes| type(bytes, pause: 0) } }
  end

  # tmux 3.6 takes keys that come together for a paste, and leaves them as they are.
  def type(bytes, pause: 0.05)
    @terminals.last[1] << bytes
    sleep pause
  end

  def options = [%w[-s], %w[-g], %w[-gw]].map { |scope| tmux("show-options", *scope) }.join

  def check
    environment = pane_environment
    server = Obentou::Tmux.server(environment)
    [].tap { |lines| Obentou::Tmux::Check.new(server, "%0").run { |state, detail| lines << [state, detail] } }
  end

  def icat(directory, setting, env: {})
    image = File.join(directory, "a.png")
    File.binwrite(image, Obentou::Graphics::Png.encode(100, 100, Random.new(1).bytes(40_000)))
    config = File.join(directory, "tmux.conf")
    File.write(config, setting)
    root = File.expand_path("../..", __dir__)
    program = [RbConfig.ruby, "-I#{root}/lib", "#{root}/bin/obentou", "icat", image].shelljoin
    start_tmux("new", "#{program}; cat", config:, env:)
  end

  def placeholders
    tmux("capture-pane", "-p").to_s.lines.map { |line| line.scan(/\u{10EEEE}[^\u{10EEEE}\s]*/) }.reject(&:empty?)
  end

  def numbers(cell) = Obentou::Graphics::Placeholder.numbers(cell)

  # The whole way: what tmux has sent makes our terminal show the image.
  def assert_image_arrives
    terminal = Obentou::Terminal.new(cols: 80, rows: 24)
    eventually("the terminal shows the image") do
      terminal.feed(@shown.slice!(0..))
      terminal.shown_placements.any?
    end
  end
end
