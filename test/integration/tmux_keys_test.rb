# frozen_string_literal: true

require "test_helper"
require "io/console"
require "pty"
require "tmpdir"

# Keys on their way through a real tmux.
class TmuxKeysTest < Test::Unit::TestCase
  LIMIT = 10 # Seconds.
  TMUX = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).map { |path| File.join(path, "tmux") }
            .find { |path| File.executable?(path) }
  CONFIG = <<~TMUX
    set -g default-shell /bin/sh
    set -s extended-keys always
    set -s escape-time 0
    set -as terminal-features ",*:extkeys"
    bind -n M-B set -g @key M-B
    bind -n C-Space set -g @key C-Space
  TMUX

  setup do
    omit "tmux is not installed" unless TMUX
    @directory = Dir.mktmpdir
    @socket = "obentou-keys-#{Process.pid}"
    @keys = File.join(@directory, "keys")
    config = File.join(@directory, "tmux.conf")
    File.write(config, CONFIG)
    environment = { "TERM" => "xterm-256color", "TMUX" => nil, "TMUX_PANE" => nil, "LC_ALL" => "en_US.UTF-8" }
    @output, @input, @pid = PTY.spawn(environment, TMUX, "-L", @socket, "-f", config, "new-session",
                                      "stty raw -echo; echo ready; exec cat -uv > '#{@keys}'")
    @output.winsize = [24, 80]
    @terminal = Obentou::Terminal.new(cols: 80, rows: 24)
    @terminal.on_reply { |bytes| @input.write(bytes) }
  end

  teardown do
    next unless @directory

    system(TMUX, "-L", @socket, "kill-server", err: File::NULL)
    [@output, @input].each { |io| io&.close }
    Process.detach(@pid) if @pid
    FileUtils.remove_entry(@directory)
  end

  # Reads what tmux draws until the block returns something.
  def wait_for(what)
    deadline = now + LIMIT
    until (found = yield)
      flunk "no #{what} from tmux" if now > deadline
      @terminal.feed(@output.read_nonblock(65_536)) if @output.wait_readable(0.02)
    end
    found
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def press(chord)
    encoder = Obentou::Input::KeyEncoder.for(@terminal, Obentou::Config.new.tap { |config| config.option_as_alt(true) })
    @input.write(encoder.encode(Obentou::Input::KeyPress.parse(chord)))
  end

  def received = File.exist?(@keys) ? File.read(@keys) : ""

  test "keys with modifiers arrive in a pane as different ones" do
    wait_for("request for the keys") { @terminal.modify_other_keys == 2 }
    wait_for("pane") { File.exist?(@keys) }
    keys = %w[return shift+return ctrl+return ctrl+tab tab ctrl+shift+1 alt+x shift+tab]
    sent = keys.to_h do |chord|
      before = received.length
      press(chord)
      [chord, wait_for(chord) { received[before..].then { |bytes| bytes unless bytes.empty? } }]
    end
    assert_equal keys.size, sent.values.uniq.size, sent.inspect
    assert_equal ["^M", "\t", "^[x", "^[[Z"], sent.values_at("return", "tab", "alt+x", "shift+tab")

    { "alt+shift+b" => "M-B", "ctrl+space" => "C-Space" }.each do |chord, name|
      press(chord)
      wait_for(name) { IO.popen([TMUX, "-L", @socket, "show", "-gqv", "@key"], &:read).chomp == name }
    end
  end
end
