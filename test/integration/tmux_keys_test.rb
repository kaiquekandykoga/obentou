# frozen_string_literal: true

require "test_helper"
require "private_tmux"

# Keys on their way through a real tmux.
class TmuxKeysTest < Test::Unit::TestCase
  include PrivateTmux

  LIMIT = 10 # Seconds.
  CONFIG = <<~TMUX
    set -g default-shell /bin/sh
    set -s extended-keys always
    set -s escape-time 0
    set -as terminal-features ",*:extkeys"
    bind -n M-B set -g @key M-B
    bind -n C-Space set -g @key C-Space
  TMUX
  # The first one with "extended-keys always".
  OLDEST = Gem::Version.new("3.2.1")
  # The modifiers and the code of the keys that have no usual sequence.
  MODIFIED = {
    "shift+return" => [2, 13], "ctrl+return" => [5, 13], "ctrl+tab" => [5, 9], "ctrl+shift+1" => [6, 33]
  }.freeze
  USUAL = { "return" => "^M", "tab" => "\t", "alt+x" => "^[x" }.freeze

  setup do
    omit "tmux is not installed" unless AVAILABLE
    @directory = Dir.mktmpdir
    @socket = ["-L", "obentou-keys-#{Process.pid}"]
    @keys = File.join(@directory, "keys")
    @printed = "".b
    @terminal = Obentou::Terminal.new(cols: 80, rows: 24)
    @terminal.on_reply { |bytes| @input.write(bytes) }
  end

  teardown do
    next unless @directory

    stop_tmux
    [@output, @input].each { |io| io&.close }
    Process.detach(@pid) if @pid
    FileUtils.remove_entry(@directory)
  end

  def start
    config = File.join(@directory, "tmux.conf")
    File.write(config, CONFIG)
    environment = { "TERM" => "xterm-256color", "TMUX" => nil, "TMUX_PANE" => nil }
    @output, @input, @pid = PTY.spawn(environment, PROGRAM, "-u", *@socket, "-f", config, "new-session",
                                      "stty raw -echo; exec cat -uv > '#{@keys}'")
    @output.winsize = [24, 80]
  end

  # "3.5a" comes after "3.5", and "next-3.9" is almost 3.9.
  def version
    @version ||= begin
      name = IO.popen([PROGRAM, "-V"], &:read)[/\Atmux (?:next-)?(\d+\.\d+[a-z]?)$/, 1]
      flunk "unknown version of tmux: #{IO.popen([PROGRAM, "-V"], &:read).inspect}" unless name
      Gem::Version.new(name.sub(/[a-z]\z/) { |letter| ".#{letter.ord - 96}" })
    end
  end

  def since?(name) = version >= Gem::Version.new(name)

  # The level that tmux asks the terminal for.
  def level = since?("3.5") ? 2 : 1

  # What a pane gets that did not ask for anything, as "cat -v" shows it.
  def expected
    modified = MODIFIED.transform_values do |modifiers, code|
      since?("3.5") ? "^[[27;#{modifiers};#{code}~" : "^[[#{code};#{modifiers}u"
    end
    # Only 3.5 makes this of "CSI Z", whatever terminal sends that.
    { **USUAL, **modified, "shift+tab" => since?("3.5") && !since?("3.6") ? "^[[27;2;9~" : "^[[Z" }
  end

  # Reads what tmux draws until the block returns something.
  def wait_for(what)
    deadline = now + LIMIT
    until (found = yield)
      flunk "no #{what} from #{about_tmux}" if now > deadline
      talk { read if @output.wait_readable(0.02) }
    end
    found
  end

  def read
    bytes = @output.read_nonblock(65_536)
    @printed << bytes
    @terminal.feed(bytes)
  end

  # Linux says that nobody is at the other end with an error, and macOS with the end of the file.
  def talk
    yield
  rescue Errno::EIO, Errno::EPIPE, EOFError
    flunk "the end of #{about_tmux}"
  end

  def about_tmux = "tmux #{version}, which printed #{@printed.inspect}"
  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def press(chord)
    encoder = Obentou::Input::KeyEncoder.for(@terminal, Obentou::Config.new.tap { |config| config.option_as_alt(true) })
    talk { @input.write(encoder.encode(Obentou::Input::KeyPress.parse(chord))) }
  end

  # What the pane gets for a key. The dot after it tells that this was all.
  def sent_by(chord)
    before = received.length
    press(chord)
    talk { @input.write(".") }
    wait_for(chord) { received[before..].then { |text| text.chomp(".") if text.end_with?(".") } }
  end

  def received = File.read(@keys)

  test "keys with modifiers arrive in a pane as different ones" do
    omit "tmux #{version} has no \"extended-keys always\"" if version < OLDEST
    start
    wait_for("request for the keys") { @terminal.modify_other_keys.positive? }
    assert_equal level, @terminal.modify_other_keys, about_tmux
    wait_for("pane") { File.exist?(@keys) }

    sent = expected.keys.to_h { |chord| [chord, sent_by(chord)] }
    assert_equal expected, sent, about_tmux
    assert_equal sent.size, sent.values.uniq.size

    { "alt+shift+b" => "M-B", "ctrl+space" => "C-Space" }.each do |chord, name|
      press(chord)
      wait_for("key #{name}") { tmux("show", "-gqv", "@key").to_s.chomp == name }
    end
  end
end
