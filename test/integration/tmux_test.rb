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
    assert_equal [@socket, tty, session, "%0"], [client.socket_arguments, client.tty, client.session, client.pane]
    assert_equal tmux("list-clients", "-F", "\#{client_pid}").to_i, client.pid
    assert_equal "cat\n", client.run("display-message", "-p", "-t", client.pane, "\#{pane_current_command}")
    tmux("split-window", "/bin/cat")
    assert_equal "%1", Obentou::Tmux.client_on(tty).pane
    assert_nil client.run("no-such-command")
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
      ["extended-keys on", "focus-events on", "allow-passthrough on", "update-environment[100] OBENTOU_SOCKET",
       "terminal-features[0]", "update-environment[0]"].each { |line| assert_include before, line }
      assert_not_nil tmux("source-file", path)
      assert_equal before, options
    end
  end

  test "the check is content with the configuration, and with nothing else" do
    with_configuration do |path|
      start_tmux(config: path)
      assert_equal ["ok"], check.map(&:first).uniq
      stop_tmux
      start_tmux
      assert_equal %w[ok check check check check], check.map(&:first)
    end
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

  test "icat shows an image in a pane" do
    Dir.mktmpdir do |directory|
      icat(directory, "set -g allow-passthrough on")
      eventually("the image arrives") { @shown.include?("\e_Ga=T,U=1,q=2,f=100,i=") && @shown.include?("m=0;") }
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

  def options = [%w[-s], %w[-g], %w[-gw]].map { |scope| tmux("show-options", *scope) }.join

  def check
    environment = pane_environment
    server = Obentou::Tmux.server(environment)
    [].tap { |lines| Obentou::Tmux::Check.new(server, "%0").run { |state, detail| lines << [state, detail] } }
  end

  def icat(directory, setting)
    image = File.join(directory, "a.png")
    File.binwrite(image, Obentou::Graphics::Png.encode(100, 100, Random.new(1).bytes(40_000)))
    config = File.join(directory, "tmux.conf")
    File.write(config, setting)
    root = File.expand_path("../..", __dir__)
    program = [RbConfig.ruby, "-I#{root}/lib", "#{root}/bin/obentou", "icat", image].shelljoin
    start_tmux("new", "#{program}; cat", config:)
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
