# frozen_string_literal: true

require "English"
require "fileutils"
require "io/console"
require "pty"
require "shellwords"
require "tmpdir"

# Runs tmux on a server that nobody else uses. TEST_TMUX chooses another build of it.
module PrivateTmux
  PROGRAM = ENV.fetch("TEST_TMUX", "tmux")
  AVAILABLE = system(PROGRAM, "-V", out: File::NULL, err: File::NULL)
  PATIENCE = 10

  # Opens a terminal with a client that has these arguments.
  def start_tmux(*arguments, config: File::NULL, socket: ["-L", "obentou-test-#{Process.pid}"], env: {})
    omit("tmux is not installed") unless AVAILABLE
    @socket = socket
    command = [PROGRAM, "-u", *socket, "-f", config, *(arguments.empty? ? %w[new /bin/cat] : arguments)]
    environment = { "TMUX" => nil, "TMUX_PANE" => nil, "TERM" => "xterm-256color", "COLORTERM" => "truecolor",
                    "OBENTOU_SOCKET" => nil, **env }
    # The end of the client leaves the terminal open for a moment.
    reader, writer, pid = PTY.spawn(environment, "/bin/sh", "-c", "stty rows 24 cols 80; #{command.shelljoin}")
    reader.winsize = [24, 80, 800, 480]
    (@terminals ||= []) << [reader, writer, pid, Thread.new { collect(reader) }]
    @shown ||= "".b
    eventually("tmux starts") { tmux("list-clients").to_s.include?(reader.path) }
    reader.path
  end

  # Asks our server.
  def tmux(*arguments)
    output = IO.popen([{ "TMUX" => nil }, PROGRAM, "-u", *@socket, *arguments, { err: File::NULL }], &:read)
    output if $CHILD_STATUS.success?
  end

  def stop_tmux
    path = tmux("display-message", "-p", "\#{socket_path}")&.chomp if @socket
    tmux("kill-server") if @socket
    FileUtils.rm_f(path) if path # tmux leaves it.
    @terminals&.each do |reader, writer, pid, thread|
      thread.kill
      [reader, writer].each(&:close)
      Process.detach(pid)
    end
    @terminals = nil
  end

  # What a program in the first pane has in its environment.
  def pane_environment
    { "TMUX" => tmux("display-message", "-p", "\#{socket_path},\#{pid},0").chomp, "TMUX_PANE" => "%0" }
  end

  def eventually(what)
    finish = Process.clock_gettime(Process::CLOCK_MONOTONIC) + PATIENCE
    until (result = yield)
      flunk("never: #{what}") if Process.clock_gettime(Process::CLOCK_MONOTONIC) > finish
      sleep 0.02
    end
    result
  end

  private

  def collect(reader)
    loop { @shown << reader.readpartial(16 * 1024) }
  rescue SystemCallError, IOError
    nil
  end
end
