# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "pty"
require "rbconfig"
require "timeout"
require "tmpdir"

# Runs the real shells, with a home of their own and without the user's files.
class ShellIntegrationTest < Test::Unit::TestCase
  SCRIPTS = File.expand_path("../../lib/obentou/shell_integration", __dir__)
  PATH = ENV.fetch("PATH", "").split(":")
  INSTALLED_BASH = ["/bin", *PATH].map { |path| File.join(path, "bash") }.uniq.select { |path| File.executable?(path) }
  # Without any bash, its name stays here, so that its tests say what is missing.
  BASH = INSTALLED_BASH.empty? ? ["bash"] : INSTALLED_BASH
  SHELLS = {
    "zsh" => ["zsh", "-f", "-i"],
    **BASH.to_h { |path| [path, [path, "--noprofile", "--norc", "-i"]] }
  }.freeze
  A = "\e]133;A;cl=line\a"
  B = "\e]133;B\a"
  PROMPT = /[%$#>] ?(?:\e[^\r\n]*)?\z/n
  C = "\e]133;C\a"

  setup { @home = File.realpath(Dir.mktmpdir) }

  teardown do
    stop
    FileUtils.remove_entry(@home)
  end

  data(SHELLS)
  test "marks the prompt, the input and the output" do |command|
    start(command, "PS1='ready> '")
    load_script
    output = type("echo lu''nch")
    assert_include output, "lunch\r\n"
    assert_match(/#{Regexp.escape(A)}ready> .*#{Regexp.escape(B)}/, output)
    assert_match(/\e\]133;D;0\a/, output)
    return unless marks_output?

    assert_match(/#{Regexp.escape(C)}lunch\r\n.*\e\]133;D;0\a.*#{Regexp.escape(A)}ready> /m, output)
  end

  data(SHELLS)
  test "reports the exit status and keeps it for the user" do |command|
    start(command, "PS1='ready> '")
    load_script
    assert_match(/\e\]133;D;7\a/, type("(exit 7)"))
    assert_include type("(exit 9); :; (exit 5)"), "\e]133;D;5\a"
    assert_match(/<5>/, type("echo \"<$?>\""))
  end

  data(SHELLS)
  test "the terminal understands it" do |command|
    start(command, "PS1='ready> '")
    load_script
    terminal = Obentou::Terminal.new(cols: 80, rows: 24)
    finished = []
    terminal.on_event { |name, *arguments| finished << arguments.first.exit_status if name == :command_finished }
    ["(exit 3)", "", "echo lunch"].each { |line| type(line) }
    terminal.feed(@all)
    assert_true terminal.last_command.at_prompt?
    assert_equal @home, terminal.cwd
    assert_equal [3, 0], finished.last(2) if marks_output?
  end

  data(SHELLS)
  test "reports the directory, whatever its name is" do |command|
    start(command, "PS1='ready> '")
    name = "a b%é弁;\\'"
    FileUtils.mkdir(File.join(@home, name))
    load_script
    output = type("cd a*")
    assert_match(%r{\e\]7;file://[^/]*#{Regexp.escape(@home)}/a%20b%25%C3%A9%E5%BC%81%3B%5C%27\a}, output)
    terminal = Obentou::Terminal.new(cols: 80, rows: 24)
    terminal.feed(output)
    assert_equal File.join(@home, name), terminal.cwd
    assert_match(/<1>/, type("x=é; echo \"<${#x}>\""), "the locale is as before")
  end

  data(SHELLS)
  test "changes nothing in another terminal" do |command|
    start(command, "PS1='ready> '", program: "other")
    load_script
    assert_not_match(/\e\]/, type("echo lunch"))
  end

  data(SHELLS)
  test "loading it twice changes nothing" do |command|
    start(command, "PS1='ready> '")
    3.times { load_script }
    output = type("echo lunch")
    assert_equal [1, 1], [output.scan("133;D").size, output.scan("133;A").size]
  end

  data(SHELLS)
  test "keeps the hooks of the user, and the status that they see" do |command|
    hooks = if zsh?(command)
              "precmd() { echo \"<hook $?>\"; PS1='new> ' }; preexec() { echo \"<run $1>\" }"
            else
              "PROMPT_COMMAND='echo \"<hook $?>\"; PS1=\"new> \"; '"
            end
    start(command, "PS1='ready> '", hooks)
    load_script
    output = type("(exit 4)")
    assert_include output, "<hook 4>"
    assert_match(/#{Regexp.escape(A)}new> .*#{Regexp.escape(B)}/, output)
    assert_include output, "<run (exit 4)>" if zsh?(command)
  end

  data(SHELLS)
  test "a prompt that is changed later is marked again, once" do |command|
    start(command, "PS1='ready> '")
    load_script
    output = type("PS1=\"(venv) $PS1\"")
    assert_match(/#{Regexp.escape(A)}\(venv\) ready> .*#{Regexp.escape(B)}/, output)
    assert_equal 1, output.scan("133;B").size
    assert_match(/#{Regexp.escape(A)}plain> .*#{Regexp.escape(B)}/, type("PS1='plain> '"))
  end

  test "zsh marks the prompt of a theme that is loaded later" do
    start(SHELLS["zsh"], "PS1='ready> '")
    load_script
    type("theme() { PS1='theme> ' }; precmd_functions+=(theme)")
    2.times { type("") }
    assert_match(/#{Regexp.escape(A)}theme> .*#{Regexp.escape(B)}/, type("echo lunch"))
  end

  data(SHELLS)
  test "works with strict options" do |command|
    start(command, "PS1='ready> '", zsh?(command) ? "setopt no_unset ksh_arrays sh_word_split" : "set -u")
    load_script
    output = type("echo lunch")
    assert_include output, "\e]133;D;0\a"
    assert_not_match(/unbound|not set|not found|bad/, @all)
  end

  test "bash keeps an array of commands" do
    bash = bash_since("5.1")
    start(bash, "PS1='ready> '", "PROMPT_COMMAND=('echo \"<one $?>\"' 'echo \"<two $?>\"')")
    load_script
    output = type("(exit 4)")
    assert_match(/133;D;4\a.*<one 4>.*<two 4>.*133;A/m, output)
  end

  test "bash keeps what the user shows before a command" do
    bash = bash_since("4.4")
    start(bash, "PS1='ready> '", "PS0='<before>'")
    load_script
    assert_include type("echo lunch"), "#{C}<before>lunch"
  end

  data(SHELLS)
  test "a script that is no shell for people does nothing" do |command|
    need(command)
    options = command.drop(1) - ["-i"]
    script = "eval \"$(cat '#{script_of(command)}')\"; echo done"
    environment = { "TERM_PROGRAM" => "obentou", "HOME" => @home }
    assert_equal "done\n", IO.popen(environment, [command.first, *options, "-c", script], err: %i[child out], &:read)
  end

  private

  def zsh?(command) = command.first == "zsh"
  def script_of(command) = File.join(SCRIPTS, zsh?(command) ? "obentou.zsh" : "obentou.bash")
  def version(bash) = Gem::Version.new(IO.popen([bash, "--version"], &:read)[/version ([\d.]+)/, 1])
  def marks_output? = zsh?(@command) || version(@command.first) >= Gem::Version.new("4.4")

  # Skips the test without this shell, or fails where all shells have to be there.
  def need(command)
    shell = command.first
    return if PATH.any? { |path| File.executable?(File.expand_path(shell, path)) }

    message = "#{shell} is not installed"
    ENV["OBENTOU_REQUIRE_SHELLS"] == "1" ? flunk(message) : omit(message)
  end

  def bash_since(oldest)
    commands = SHELLS.values.reject { |command| zsh?(command) }
    need(commands.first)
    commands.find { |command| version(command.first) >= Gem::Version.new(oldest) } || omit("there is no bash #{oldest}")
  end

  def start(command, *setup, program: "obentou")
    need(command)
    @command = command
    environment = { "HOME" => @home, "ZDOTDIR" => @home, "TERM" => "xterm-256color", "TERM_PROGRAM" => program,
                    "LC_ALL" => "en_US.UTF-8", "HISTFILE" => nil, "PROMPT_COMMAND" => nil, "PS1" => nil,
                    "BASH_ENV" => nil, "BASH_SILENCE_DEPRECATION_WARNING" => "1", "INPUTRC" => "/dev/null" }
    @reading, @writing, @pid = PTY.spawn(environment, *command, chdir: @home)
    @reading.winsize = [24, 200]
    @all = read_until(/#{PROMPT}/n)
    type(setup.join("; "))
  end

  def load_script = type("eval \"$(cat '#{script_of(@command)}')\"")

  # Runs a command and returns what the shell shows until it waits after it.
  def type(line)
    @writing.write("#{line}\n")
    output = read_until(/\n.*#{PROMPT}/mn)
    @all << output
    output
  end

  # Reads until there is a prompt, and nothing after it for a moment.
  def read_until(pattern)
    output = "".b
    Timeout.timeout(20) do
      output << @reading.readpartial(4096) until !@reading.wait_readable(0.05) && output.match?(pattern)
    end
    output.force_encoding(Encoding::UTF_8)
  end

  def stop
    return unless @pid

    Process.kill(:KILL, @pid)
    Process.wait(@pid)
  rescue SystemCallError
    nil # It has ended.
  ensure
    [@reading, @writing].compact.each(&:close)
  end
end
