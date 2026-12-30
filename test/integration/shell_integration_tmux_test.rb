# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "pty"
require "timeout"
require "tmpdir"

# Runs the real shells in a pane of a tmux of their own, without the user's files.
class ShellIntegrationTmuxTest < Test::Unit::TestCase
  SCRIPTS = File.expand_path("../../lib/obentou/shell_integration", __dir__)
  PATH = ENV.fetch("PATH", "").split(":")
  BASH = ["/bin", *PATH].map { |path| File.join(path, "bash") }.uniq.select { |path| File.executable?(path) }
  SHELLS = { "zsh" => %w[zsh -f -i], **BASH.to_h { |path| [path, [path, "--noprofile", "--norc", "-i"]] } }.freeze
  PROMPT = /^\S*> *(?:\[right\])?\n*\z/
  REPORT = /\e\]8133;([^\a\e]*)(?:\a|\e\\)/n

  def setup
    omit("tmux is not installed") unless installed?("tmux")
    @home = File.realpath(Dir.mktmpdir)
    @server = "obentou-shell-#{Process.pid}-#{object_id}"
    @prompts = 0
    @shown = "".b
  end

  def teardown
    return unless @home

    socket = tmux("display-message", "-p", "\#{socket_path}").chomp
    end_programs
    tmux("kill-server")
    FileUtils.rm_f(socket) if socket.end_with?(@server) # tmux leaves it.
    detach
    FileUtils.remove_entry(@home)
  end

  data(SHELLS)
  test "tmux finds the prompts" do |command|
    need_prompt_marks
    start(command)
    enter("echo lunch", "echo 'rice", "tea'", "echo dinner")
    tmux("copy-mode")
    lines = Array.new(3) { previous_prompt }
    assert_equal ["ready> echo dinner", "ready> echo 'rice", "ready> echo lunch"], lines
  end

  test "tmux finds a prompt of two lines once, with one at the right" do
    need_prompt_marks
    start(SHELLS["zsh"], "RPROMPT='[right]'")
    enter("PS1=$'above\\nready> '", "echo lunch")
    tmux("copy-mode")
    assert_equal ["above", "above", "ready> PS1=$'above\\nready> '"],
                 Array.new(3) { previous_prompt.sub(/ +\[right\]\z/, "") }
  end

  data(SHELLS)
  test "tmux knows the directory" do |command|
    start(command)
    enter("mkdir 'a b'", "cd 'a b'")
    path = tmux("display-message", "-p", "\#{pane_path}").strip
    omit("this tmux has no pane_path") if path.empty?
    assert_match(%r{\Afile://[^/]*#{Regexp.escape(@home)}/a%20b\z}, path)
  end

  data(SHELLS)
  test "reports commands to the terminal outside" do |command|
    start(command)
    attach
    enter("(exit 3)", "", "echo lunch")
    expected = [started("(exit 3)"), "D;%0;3", started("echo lunch"), "D;%0;0"]
    assert_equal reports?(command) ? expected : [], reports
  end

  data(SHELLS)
  test "encodes what it reports" do |command|
    omit("it cannot tell when a command begins") unless reports?(command)
    start(command, "mkdir 'é;b'", "cd 'é;b'")
    attach
    enter("echo 'a;b%é' \"弁", "c\"")
    text = "echo 'a;b%é' \"弁\nc\""
    assert_equal [started(text, "#{@home}/é;b"), "D;%0;0"], reports
  end

  data(SHELLS)
  test "encodes control characters and invalid bytes" do |command|
    start(command)
    encode = zsh?(command) ? "_obentou_encode $'\\e\\a\\377\\n;'; echo \"<$REPLY>\"" : bash_encode("$'\\e\\a\\377\\n;'")
    enter(encode)
    assert_include screen, "<%1B%07%FF%0A%3B>"
  end

  data(SHELLS)
  test "cuts a long command between two characters" do |command|
    omit("it cannot tell when a command begins") unless reports?(command)
    start(command)
    attach
    %w[x é].each do |character|
      line = ": #{character * 6000}"
      started_at = now
      enter(line)
      assert_operator now - started_at, :<, 5
      text = reports.grep(/\AC/).last.split(";")[2]
      assert_operator text.bytesize, :<=, 4096
      assert_operator text.bytesize, :>, 4080
      assert_true line.start_with?(decode(text)), "no part of a character"
    end
  end

  data(SHELLS)
  test "shows nothing when tmux does not pass it on" do |command|
    start(command)
    tmux("set-option", "-g", "allow-passthrough", "off")
    attach
    enter("echo lunch")
    assert_equal ["ready> echo lunch", "lunch", "ready>"], screen.lines(chomp: true).map(&:rstrip).reject(&:empty?)
    assert_empty reports
    assert_not_include @shown, "8133"
  end

  # Older versions do not know all of the marks.
  data(SHELLS)
  test "shows nothing of the marks" do |command|
    start(command)
    attach
    enter("echo lunch", "echo 'rice", "tea'", "")
    expected = ["ready> echo lunch", "lunch", "ready> echo 'rice", "#{"quote" if zsh?(command)}> tea'", "rice", "tea",
                "ready>", "ready>"]
    wait_until("all prompts") { screen.scan(/^ready>/).size == 4 }
    assert_equal expected, screen.lines(chomp: true).map(&:rstrip).reject(&:empty?)
  end

  data(SHELLS)
  test "reports nothing for a pane with a strange name" do |command|
    start(command, load: false)
    attach
    enter("TMUX_PANE='%0;x'", loading(command), "echo lunch")
    assert_empty reports
  end

  data(SHELLS)
  test "does nothing in another terminal that was started in tmux" do |command|
    start(command, load: false)
    attach
    enter("TERM_PROGRAM=other", loading(command), "echo lunch")
    assert_empty reports
    assert_not_include screen, "_obentou"
    enter("echo \"<${PS1}>\"")
    assert_include screen, "<ready> >"
  end

  data(SHELLS)
  test "loading it twice reports once" do |command|
    start(command)
    enter(loading(command), loading(command))
    attach
    enter("echo lunch")
    assert_equal reports?(command) ? [started("echo lunch"), "D;%0;0"] : [], reports
  end

  data(SHELLS)
  test "a shell inside and one in its place report too" do |command|
    omit("it cannot tell when a command begins") unless reports?(command)
    start(command)
    attach
    ["", "exec "].each do |how|
      enter("#{how}#{command.join(" ")}", "PS1='ready> '", loading(command), "echo inside")
      assert_equal [started("echo inside"), "D;%0;0"], reports.last(2)
    end
    enter("exit 6")
    assert_equal [started("exit 6"), "D;%0;6"], reports.last(2)
    assert_not_match(/not found|unbound/, screen)
  end

  data(SHELLS)
  test "works with strict options in tmux" do |command|
    start(command, load: false)
    enter(zsh?(command) ? "setopt no_unset ksh_arrays sh_word_split" : "set -u", loading(command))
    attach
    enter("echo lunch")
    assert_equal reports?(command) ? [started("echo lunch"), "D;%0;0"] : [], reports
    assert_not_match(/unbound|not set|not found|bad/, screen.lines.grep_v(/eval/).join)
  end

  # tmux 3.8 runs a hook for each of them.
  data(SHELLS)
  test "tells tmux the end of a command once" do |command|
    omit("it cannot tell when a command begins") unless reports?(command)
    start(command)
    assert_equal ["133;D;0", "133;D;4"], output_of("printf foo", "", "(exit 4)").scan(/133;D;\d+/)
  end

  test "zsh ends a command also without its mark for a missing line break" do
    start(SHELLS["zsh"], "unsetopt prompt_sp")
    attach
    assert_equal ["133;D;4"], output_of("(exit 4)").scan(/133;D;\d+/)
    assert_equal [started("(exit 4)"), "D;%0;4"], reports
  end

  test "bash reports no text for a command that is not in the history" do
    start(reporting_bash, "HISTCONTROL=ignorespace")
    attach
    enter("echo lunch", " echo secret", "echo lunch", "set +o history", "echo hidden")
    texts = reports.grep(/\AC/).map { |report| decode(report.split(";")[2]) }
    assert_equal ["echo lunch", "", "echo lunch", "set +o history", ""], texts
  end

  data("ignoredups" => ["ignoredups", "echo b"], "erasedups" => ["erasedups", "echo b"],
       "ignoreboth" => ["ignoreboth", ""])
  test "bash reports a command that is repeated, unless it can be a hidden one" do |(control, repeated)|
    start(reporting_bash, "HISTCONTROL=#{control}", "HISTTIMEFORMAT='%F '")
    attach
    enter("echo a", "echo b", "echo b", "echo a")
    texts = reports.grep(/\AC/).map { |report| decode(report.split(";")[2]) }
    assert_equal ["echo a", "echo b", repeated, "echo a"], texts
  end

  test "bash keeps what the user has" do
    start(reporting_bash, "PS0='<before>'")
    enter("(exit 5)", "echo \"<$?>\"", "true last", "echo \"<$_>\"", "false | true", "echo \"<${PIPESTATUS[*]}>\"",
          "sleep 0 & wait $!", "echo jobs; jobs", "history 2")
    ["<before><5>", "<before><last>", "<before><1 0>", "<before>jobs\nready>"].each do |text|
      assert_include screen, text
    end
    assert_match(/^<before> +\d+  echo jobs; jobs\n +\d+  history 2$/, screen)
    assert_not_include screen, "_obentou"
  end

  test "bash keeps the matches of the user" do
    start(reporting_bash)
    enter("[[ lunch =~ l(.*)h ]]", "echo \"<${BASH_REMATCH[1]-}>\"")
    assert_include screen, "<unc>"
  end

  test "bash keeps the DEBUG trap of the user" do
    start(reporting_bash, "trap 'debugged+=(\"$BASH_COMMAND\")' DEBUG")
    enter("debugged=()", "echo lunch", "printf '<%s>' \"${debugged[@]}\"; echo")
    assert_include screen, "<echo lunch>"
    assert_not_include screen, "report_start"
    enter("trap -p DEBUG")
    assert_include screen, "trap -- 'debugged+=("
  end

  test "bash shows nothing of it when prompts are not expanded" do
    start(reporting_bash)
    attach
    enter("shopt -u promptvars", "echo lunch", "shopt -s promptvars", "echo dinner")
    assert_not_include screen, "_obentou"
    assert_equal [started("shopt -u promptvars"), "D;%0;0", started("echo dinner"), "D;%0;0"], reports
  end

  private

  def zsh?(command) = command.first == "zsh"
  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  def installed?(name) = PATH.any? { |path| File.executable?(File.expand_path(name, path)) }
  def bash_encode(text) = "f() { local encoded; _obentou_encode #{text}; echo \"<$encoded>\"; }; f"
  def loading(command) = "eval \"$(cat '#{SCRIPTS}/obentou.#{zsh?(command) ? "zsh" : "bash"}')\""
  def decode(text) = text.b.gsub(/%(\h\h)/n) { ::Regexp.last_match(1).hex.chr }.force_encoding(Encoding::UTF_8)
  def encode(text) = text.b.gsub(%r{[^A-Za-z0-9/._~-]}n) { |byte| format("%%%02X", byte.ord) }
  def started(text, directory = @home) = "C;%0;#{encode(text)};#{encode(directory)}"
  def reporting_bash = SHELLS.values.find { |shell| !zsh?(shell) && reports?(shell) } || omit("there is no bash 4.4")

  def reports?(command)
    return true if zsh?(command)

    Gem::Version.new(IO.popen([command.first, "--version"], &:read)[/version ([\d.]+)/, 1]) >= Gem::Version.new("4.4")
  end

  def tmux(*arguments)
    output, = Timeout.timeout(10) { Open3.capture2e("tmux", "-L", @server, "-f", File::NULL, *arguments) }
    output.force_encoding(Encoding::UTF_8)
  end

  def start(command, *setup, load: true)
    omit("#{command.first} is not installed") unless installed?(command.first)
    environment = { "HOME" => @home, "ZDOTDIR" => @home, "LC_ALL" => "en_US.UTF-8", "INPUTRC" => File::NULL,
                    "BASH_SILENCE_DEPRECATION_WARNING" => "1", "PS1" => "ready> " }
    unset = %w[HISTFILE HISTCONTROL PROMPT_COMMAND BASH_ENV TMUX TMUX_PANE].flat_map { |name| ["-u", name] }
    set = environment.map { |name, value| "#{name}=#{value}" }
    Timeout.timeout(10) do
      system("env", *unset, *set, "tmux", "-u", "-L", @server, "-f", File::NULL, "new-session", "-d", "-x", "200",
             "-y", "50", "-c", @home, *command, exception: true)
    end
    tmux("set-option", "-g", "allow-passthrough", "on")
    wait_until("the shell") { screen.match?(/\S/) }
    write("PS1='ready> '")
    wait_until("the prompt") { screen.match?(/^ready> *\n*\z/) }
    enter(*setup) unless setup.empty?
    enter(loading(command)) if load
    enter("clear") # Also moves what was typed before out of the way.
    tmux("clear-history")
  end

  def screen = tmux("capture-pane", "-p", "-J")
  def write(line) = tmux("send-keys", "-l", "--", "#{line}\r")

  # Types lines, and waits after each of them until the shell waits for the next one.
  def enter(*lines)
    lines.each do |line|
      before = cursor
      write(line)
      wait_until("a prompt after #{line[0, 80]}") { cursor != before && screen.match?(PROMPT) }
    end
  end

  # Runs lines, and returns what the shell has written to tmux.
  def output_of(*lines)
    log = File.join(@home, "log")
    tmux("pipe-pane", "cat > '#{log}'")
    enter(*lines)
    wait_until("the output") { File.exist?(log) && File.binread(log).scan("133;A").size >= lines.size }
    File.binread(log)
  end

  def cursor = tmux("display-message", "-p", "\#{history_size} \#{cursor_y}")

  # Returns the line that it has moved to. The one that the copy mode knows can have tmux's position in it.
  def previous_prompt
    tmux("send-keys", "-X", "previous-prompt")
    row = tmux("display-message", "-p", "\#{copy_cursor_y} \#{scroll_position}").split.map(&:to_i).reduce(:-).to_s
    tmux("capture-pane", "-p", "-S", row, "-E", row).chomp
  end

  # Older versions ignore them. One that is built from the source can have no number.
  def need_prompt_marks
    version = IO.popen(%w[tmux -V], &:read)[/\d+\.\d+/]
    omit("tmux #{version} does not know prompts") if version && Gem::Version.new(version) < Gem::Version.new("3.4")
  end

  # The server does not wait for them when it ends, and a shell can still write its history then.
  def end_programs
    tmux("set-option", "-g", "remain-on-exit", "on")
    tmux("list-panes", "-a", "-F", "\#{pane_pid}").scan(/^\d+$/) do |pid|
      Process.kill(:KILL, pid.to_i)
    rescue Errno::ESRCH
      nil # It has ended.
    end
    wait_until("the end of the programs") { !tmux("list-panes", "-a", "-F", "<\#{pane_dead}>").include?("<0>") }
  end

  # A terminal that keeps what tmux sends to it. It always reads, as tmux skips output for one that is slow.
  def attach
    environment = { "TERM" => "xterm-256color", "TMUX" => nil, "LC_ALL" => "en_US.UTF-8" }
    @reading, @writing, @client = PTY.spawn(environment, "tmux", "-u", "-L", @server, "-f", File::NULL, "attach")
    @reading.winsize = [51, 200]
    @reader = Thread.new { read_client }
    wait_until("the client") { tmux("list-clients").include?("200x51") && @shown.include?("ready>") }
  end

  def read_client
    loop { @shown << @reading.readpartial(65_536) }
  rescue SystemCallError, IOError
    nil # It has ended.
  end

  # Returns the reports so far. The mark comes after all of them.
  def reports
    mark = "mark-#{@prompts += 1}"
    tmux("set-option", "-g", "status-left", "#{mark} ")
    wait_until("the client") { @shown.include?(mark) }
    @shown.scan(REPORT).flatten
  end

  def detach
    return unless @client

    Process.kill(:KILL, @client)
    Process.wait(@client)
  rescue SystemCallError
    nil # It has ended.
  ensure
    @reader&.kill&.join
    [@reading, @writing].compact.each(&:close)
  end

  def wait_until(what)
    limit = now + 15
    until yield
      flunk("waited for #{what}:\n#{screen}") if now > limit
      sleep(0.01)
    end
  end
end
