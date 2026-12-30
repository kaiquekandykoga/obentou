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
    File.write(@config, "set -g default-command \"PS1='pane> ' #{BASH} --norc --noprofile -i\"\n" \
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
  def pane_ready? = @app.terminal.alternate? && @app.api.text.include?("pane>")
  def clients = tmux("list-clients", "-F", "\#{client_session}").to_s.lines(chomp: true)

  # Of the client in the window.
  def state(format) = tmux("display-message", "-p", "-c", session.tty, format).to_s.chomp

  def knows_prompts?
    tmux("-f", @config, "new-session", "-d", "-s", "look")
    tmux("list-keys", "-T", "copy-mode").to_s.include?("previous-prompt")
  ensure
    tmux("kill-session", "-t", "look")
  end
end
