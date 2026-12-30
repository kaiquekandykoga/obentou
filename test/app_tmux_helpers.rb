# frozen_string_literal: true

require "app_helpers"
require "private_tmux"

# Hidden windows with a real tmux, on servers that nobody else can reach.
module AppTmuxHelpers
  include AppHelpers
  include DialogHelpers
  include PrivateTmux

  BASH = ENV["PATH"].split(":").map { |path| File.join(path, "bash") }.find { |path| File.executable?(path) }
  RETURN = "\r"
  # Seconds.
  SCRIPT_LIMIT = 12

  def self.included(test)
    test.setup { use_private_tmux }
    test.teardown { leave_private_tmux if @environments }
  end

  private

  def use_private_tmux
    omit("tmux is not installed") unless AVAILABLE
    omit("bash is not installed") unless BASH
    # The path of a socket has to be short.
    @root = File.realpath(Dir.mktmpdir("obt", "/tmp"))
    use_environment("TMUX_TMPDIR" => @root, "TMUX" => nil, "TMUX_PANE" => nil, "HOME" => @root, "SHELL" => "/bin/sh",
                    "PATH" => "#{link_tmux}:#{ENV.fetch("PATH")}")
    @socket = ["-L", "obt-#{Process.pid}"]
    @config = File.join(@root, "tmux.conf")
    File.write(@config, "set -g default-command \"exec env PS1='pane> ' #{BASH} --norc --noprofile -i\"\n" \
                        "set -g status off\nset -g escape-time 0\n")
  end

  def leave_private_tmux
    stop_tmux
    @socket = ["-L", "default"] # It is in our directory.
    stop_tmux
    @environments.each { |environment, before| environment.replace(before) }
    FileUtils.remove_entry(@root)
  end

  # Programs start with the environment from before Bundler. If ours did not reach
  # them, they would find the tmux of the user: then nothing may run at all.
  def use_environment(variables)
    all = [ENV, (Bundler::ORIGINAL_ENV if defined?(Bundler))].compact
    environments = all.map { |environment| [environment, environment.to_h.dup] }
    all.each do |environment|
      variables.each do |name, value|
        value ? environment[name] = value : environment.delete(name)
      end
    end
    seen = %w[TMUX_TMPDIR PATH].map { |name| Obentou::Tmux::Subprocess.output(["/usr/bin/printenv", name])&.chomp }
    @environments = environments if seen == variables.values_at("TMUX_TMPDIR", "PATH")
    return if @environments

    environments.each { |environment, before| environment.replace(before) }
    flunk("the tests would reach the tmux of the user")
  end

  # Our tmux, by the name that a user types.
  def link_tmux
    File.join(@root, "bin").tap do |directory|
      Dir.mkdir(directory)
      paths = ENV.fetch("PATH").split(":").map { |path| File.join(path, PROGRAM) }
      File.symlink([PROGRAM, *paths].find { |path| path.include?("/") && File.executable?(path) },
                   File.join(directory, "tmux"))
    end
  end

  # A script has to get to its end. If it does not, the message says where it was.
  def run_app(...)
    @steps = @stop = nil
    super.tap { flunk(@stop || describe_stop) if @steps&.any? }
  end

  def script(terminal, *parts)
    @steps = parts
    @number = 1
    terminal.after(SCRIPT_LIMIT) do # What is there now is gone when the window is closed.
      @stop = describe_stop
      terminal.quit
    end
    terminal.after(0.03, &look = lambda do |_|
      if @steps.first&.first&.call
        @number += 1
        @steps.shift.last.call
      end
      terminal.after(0.03, &look) if @steps.any?
    end)
  end

  def describe_stop
    line = @steps.first.first.source_location.last
    shown = tmux("capture-pane", "-p", "-t", "work:") || "(no such pane)"
    "step #{@number} was waiting for the condition in line #{line}\n" \
      "-- the window (alternate: #{@app.terminal.alternate?}):\n#{@app.api.text.rstrip}\n" \
      "-- the bar and all entries of the list:\n#{[bar, *list_entries].join("\n")}\n" \
      "-- the pane:\n#{shown.rstrip}\n" \
      "-- the clients:\n#{tmux("list-clients") || "(no server)"}"
  end

  # Also those that do not match what is typed.
  def list_entries = @app.instance_variable_get(:@input).dialog&.instance_variable_get(:@texts)

  # Some systems know no alternate screen for this terminal, such as FreeBSD.
  def without_alternate_screen
    File.write(@config, "set -g terminal-overrides ',*:smcup@:rmcup@'\n", mode: "a")
  end

  # The block returns the parts of a script.
  def run_shell(*command, configure: nil, **)
    command = ["/bin/sh", "-i"] if command.empty?
    run_app(*command, **) do |config|
      config.window(columns: 70, rows: 12, padding: 0)
      config.env("PS1" => "ready> ", "ENV" => nil, "HISTFILE" => nil)
      configure&.call(config)
      config.on(:start) do |terminal|
        silence_notifications
        script(terminal, *yield(terminal))
      end
    end
  end

  def run_in_tmux(**)
    run_shell(**) do |terminal|
      attach = "tmux -u #{@socket.join(" ")} -f #{@config} new-session -s work\n"
      [[-> { terminal.text.include?("ready>") }, -> { terminal.send_text(attach) }], *yield(terminal)]
    end
  end

  # As if a window with tmux had been closed.
  def leave_session
    tmux("-f", @config, "new-session", "-d", "-s", "work")
    tmux = Obentou::SavedState::Attached.new(socket: @socket, session: "work")
    saved_state.write(Obentou::SavedState::State.new(geometry: nil, font_size: nil, settings: nil, directory: nil,
                                                     history: "", screen: "", tmux:))
  end

  def silence_notifications
    @app.instance_variable_get(:@alerts).define_singleton_method(:show) { |*| nil }
  end

  # While the block runs, nothing answers.
  def without_method(owner, name)
    original = owner.instance_method(name)
    owner.define_method(name) { nil }
    yield
  ensure
    owner.define_method(name, original)
  end

  def saved_state = Obentou::SavedState.new(File.join(@root, "state", "session.json"))
  def saved = saved_state.take
  def session = @app.instance_variable_get(:@session)
  def idle? = @app.instance_variable_get(:@tmux).instance_variable_get(:@jobs).empty?
  def offered? = @app.instance_variable_get(:@input).asks?(:reattach)
  def pane_text = tmux("capture-pane", "-p", "-t", "work:").to_s.lines.map(&:rstrip).join("\n")
  def shows?(text) = pane_text.include?(text)
  def pane_ready? = @app.api.text.include?("pane>")
  def clients = tmux("list-clients", "-F", "\#{client_session}").to_s.lines(chomp: true)

  # Of the client in the window.
  # "display-message" would choose a session itself.
  def state(format)
    lines = tmux("list-clients", "-F", "\#{client_tty} #{format}").to_s.lines(chomp: true)
    lines.find { |line| line.start_with?("#{session.tty} ") }.to_s.delete_prefix("#{session.tty} ")
  end

  # Before version 3.4, tmux forgot the marks of prompts.
  def knows_prompts? = !IO.popen([PROGRAM, "-V"], &:read).match?(/ 3\.[0-3]/)
end
