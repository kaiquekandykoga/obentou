# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "pty"
require "rbconfig"
require "timeout"
require "tmpdir"

# Runs the real shells, with a home of their own and without the user's files.
module ShellHelpers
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
  NEXT = "\e]133;A;k=s\a"
  RIGHT = "\e]133;A;k=r\a"

  def setup = @home = File.realpath(Dir.mktmpdir)

  def teardown
    stop
    FileUtils.remove_entry(@home)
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

  def loading = "eval \"$(cat '#{script_of(@command)}')\""
  def load_script = type(loading)

  # Runs a command and returns what the shell shows until it waits after it.
  def type(line)
    @writing.write("#{line}\n")
    output = read_until(/\n.*#{PROMPT}/mn)
    @all << output
    output
  end

  # Returns what a terminal knows of the commands: their output and their exit status.
  def run_in_terminal(*lines)
    finish(lines).map { |command| [@terminal.output_of(command), command.exit_status] }
  end

  # Returns what a terminal takes for the text of the commands, with its lines.
  def texts_of(*commands)
    finish(commands).map { |command| @terminal.text_of(command, lines: true) }
  end

  # Runs commands, each of which can have several lines, and returns those that have ended.
  def finish(commands)
    @terminal = Obentou::Terminal.new(cols: 200, rows: 24, history_limit: 100)
    @terminal.feed(@all)
    finished = []
    @terminal.on_event { |name, command| finished << command if name == :command_finished }
    commands.flatten.each { |line| @terminal.feed(type(line)) }
    finished
  end

  def prompts_without_marks(*names)
    names.map do |name|
      type("print -r -- \"<<${(V)#{name}}>>\"")[/<<(.*)>>\r/, 1].gsub(/%\{\^\[\]133;[^^]*\^G%\}/, "")
    end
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

class ShellIntegrationTest < Test::Unit::TestCase
  include ShellHelpers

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

  # zsh shows a % there, before it runs any hook.
  test "zsh's mark for a missing line break is no output" do
    start(SHELLS["zsh"], "PS1='ready> '")
    load_script
    type("(exit 3)")
    commands = run_in_terminal("printf foo", "printf bar; (exit 7)", "", "echo lunch", "printf 'a\\n\\n'", "(exit 4)")
    assert_equal [["foo", 0], ["bar", 7], ["lunch", 0], ["a\n", 0], ["", 4]], commands
    assert_match(/foo.*%.*\r/, @all, "the user still sees the mark")
  end

  test "zsh ends a command also without its mark for a missing line break" do
    start(SHELLS["zsh"], "PS1='ready> '", "unsetopt prompt_sp")
    load_script
    assert_equal [["lunch", 0], ["", 4]], run_in_terminal("echo lunch", "(exit 4)")
  end

  data("another" => ["PROMPT_EOL_MARK='<no end>'", /\A<no end>\z/], "none" => ["PROMPT_EOL_MARK=", /\A\z/],
       "the usual one" => ["unset PROMPT_EOL_MARK", /%/])
  test "zsh keeps the look of the mark for a missing line break" do |(setting, look)|
    start(SHELLS["zsh"], "PS1='ready> '", setting)
    before = type("printf foo")[/foo\K.*?(?= {9})/]
    assert_match(look, before)
    load_script
    assert_equal "\e]133;D;0\a#{before}", type("printf foo")[/\e\]133;C\afoo\K.*?(?= {9})/]
  end

  test "zsh has its status once in a mark that a hook changes" do
    start(SHELLS["zsh"], "PS1='ready> '", "precmd() { PROMPT_EOL_MARK=\"${PROMPT_EOL_MARK-}+\" }")
    load_script
    3.times { type("printf foo") }
    output = type("printf foo")
    assert_match(/foo\e\]133;D;0\a\+\++ /, output)
    assert_equal 2, output.scan("133;D").size, "in the mark, and by the hook"
  end

  data(SHELLS)
  test "the prompts of continued lines are no part of a command" do |command|
    start(command, "PS1='ready> '")
    load_script
    lines = [["echo 'a", "b'"], ["for i in 1 2; do", "echo $i", "done"], ["cat <<END", "rice", "END"]]
    texts = texts_of(*lines)
    assert_equal 5, @all.scan(/#{Regexp.escape(NEXT)}[^\e]*> #{Regexp.escape(B)}/).size
    assert_equal lines.map { |parts| parts.join("\n") }, texts if marks_output?
  end

  data("RPROMPT" => "RPROMPT", "RPS1" => "RPS1")
  test "the prompt at the right in zsh is no part of a command" do |name|
    start(SHELLS["zsh"], "PS1='ready> '", "#{name}='[right]'")
    load_script
    long = "echo #{"rice " * 38}".strip # There is no room for the prompt beside it.
    assert_equal ["echo hi", long, "echo 'a\nb'"], texts_of("echo hi", long, ["echo 'a", "b'"])
    assert_include @all, "#{RIGHT}[right]#{B}"
  end

  data("RPROMPT2" => "RPROMPT2", "RPS2" => "RPS2")
  test "the prompt at the right of continued lines in zsh is no part of a command" do |name|
    start(SHELLS["zsh"], "PS1='ready> '", "#{name}='[%_]'")
    load_script
    assert_equal ["echo 'a\nb'"], texts_of(["echo 'a", "b'"])
    assert_include @all, "#{RIGHT}[quote]#{B}"
  end

  test "zsh marks the prompts that a hook changes each time, once" do
    start(SHELLS["zsh"], "PS1='ready> '", "precmd() { RPROMPT=\"[$?]\"; PS2=\"+$PS2\"; RPS2=\"-$RPS2\" }")
    load_script
    assert_equal ["(exit 3)", "echo hi", "echo 'a\nb'"], texts_of("(exit 3)", "echo hi", ["echo 'a", "b'"])
    assert_include @all, "#{RIGHT}[3]#{B}"
    { "RPROMPT" => "k=r", "PS2" => "k=s", "RPS2" => "k=r" }.each do |name, mark|
      shown = type("print -r -- \"<<${(V)#{name}}>>\"")[/<<%.*>>/]
      assert_equal [1, 1], [mark, "133;B"].map { |text| shown.scan(text).size }, name
    end
  end

  data("not set" => ["unset RPS1 RPS2", "<0 0>"], "empty" => ["RPS1= RPS2=", "<1 1>"])
  test "zsh gets no prompt at the right that the user does not have" do |(setting, state)|
    start(SHELLS["zsh"], "PS1='ready> '", setting)
    look = "echo \"<${+RPS1}$RPS1 ${+RPS2}$RPS2>\""
    assert_include type(look), state
    load_script
    2.times { assert_include type(look), state }
    assert_not_include @all, RIGHT
  end

  # As with PS1, the shell inside gets marks that do no harm.
  test "a zsh gets usable prompts from the environment of another one" do
    start(SHELLS["zsh"], "export PS1='ready> ' PS2='more> ' RPS1='[right]'")
    load_script
    type("zsh -f -i")
    assert_equal ["ready> ", "more> ", "[right]"], prompts_without_marks("PS1", "PS2", "RPS1")
    load_script
    assert_equal ["echo hi", "echo 'a\nb'"], texts_of("echo hi", ["echo 'a", "b'"])
  end

  # The command that has started it still runs.
  test "a zsh in a zsh does not end the command of the outer one" do
    start(SHELLS["zsh"], "PS1='ready> '", "export PROMPT_EOL_MARK='<no end>'")
    load_script
    type("printf foo")
    assert_not_match(/133;D/, type("zsh -f -i"))
    assert_not_match(/133;D/, type("PS1='ready> '"))
    assert_not_match(/133;D/, load_script)
    assert_match(/foo\e\]133;D;0\a/, type("printf foo"))
    assert_match(/133;D;6/, type("exit 6"))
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
end

# The files of the user can be loaded again in a shell that runs.
class ShellReloadTest < Test::Unit::TestCase
  include ShellHelpers

  data(SHELLS)
  test "loading it twice changes nothing" do |command|
    start(command, "PS1='ready> '")
    3.times { load_script }
    output = type("echo lunch")
    # zsh tells the end in its mark for a missing line break, and again without it.
    ends = zsh?(command) ? 2 : 1
    assert_equal [ends, 1], [output.scan("133;D").size, output.scan("133;A").size]
  end

  data(SHELLS)
  test "loading the settings again brings back what they have replaced" do |command|
    hooks = if zsh?(command) then "hook() { echo \"<hook $?>\" }; precmd_functions=(hook); preexec_functions=()"
            else "PROMPT_COMMAND='echo \"<hook $?>\"'; PS0="
            end
    settings = File.join(@home, "settings")
    File.write(settings, "PS1='ready> '; PS2='more> '\n#{hooks}\neval \"$(cat '#{script_of(command)}')\"\n(exit 6)\n")
    start(command, "PS1='ready> '")
    2.times { type("source #{settings}") }
    output = type("source #{settings}")
    assert_include output, "\e]133;D;6\a"
    assert_include output, "<hook 6>"
    output = type("(exit 4)")
    assert_equal marks_output? ? 1 : 0, output.scan(C).size
    assert_equal 1, output.scan(A).size
    assert_equal 1, output.scan("\e]7;file:").size
    assert_equal ["<hook 4>"], output.scan(/<hook \d+>/)
    assert_include output, "\e]133;D;4\a"
    assert_equal 1, type("echo 'a\nb'").scan("#{NEXT}more> #{B}").size
  end

  { "with others around them" => ["PROMPT_COMMAND=\"true; $PROMPT_COMMAND; true\"", 0],
    "in a list that was text" => ["PROMPT_COMMAND+=(true)", 4],
    "in a new list" => ["PROMPT_COMMAND=(true true)", 4],
    "in a list with one of them" => ["PROMPT_COMMAND=(true _obentou_mark_prompt)", 4],
    "in new text" => ["unset PROMPT_COMMAND; PROMPT_COMMAND='true;'", 4],
    "without any others" => ["unset PROMPT_COMMAND", 4] }.each do |name, (change, status)|
    data(SHELLS.except("zsh"))
    test "bash gets the commands that are missing, #{name}" do |command|
      start(command, "PS1='ready> '", "set -u")
      load_script
      type(change)
      2.times { load_script }
      output = type("(exit 4)")
      assert_equal [["133;D;#{status}"], 1, 1],
                   [output.scan(/133;D;\d+/), output.scan("\e]7;file:").size, output.scan(A).size]
      assert_not_match(/unbound|not found/, @all)
      assert_not_match(/^PROMPT_COMMAND=/, type("export PROMPT_COMMAND; #{loading}; env"))
    end
  end
end
