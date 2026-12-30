# frozen_string_literal: true

require "test_helper"
require "pty"
require "rbconfig"
require "timeout"
require "tmpdir"

class SessionTest < Test::Unit::TestCase
  def start(*command, **)
    @woken = Queue.new
    @session = Obentou::Session.new(command:, cols: 40, rows: 10, **) { @woken << true }
  end

  teardown { @session&.close }

  # Collects output until it matches or the program ends.
  def read_until(pattern)
    output = +""
    Timeout.timeout(10) do
      until output.match?(pattern) || (@session.closed? && !@session.output?)
        @woken.pop(timeout: 0.05)
        while (chunk = @session.take) do output << chunk end
      end
    end
    output
  end

  test "runs a program on a terminal of the right size" do
    start("/bin/sh", "-c", "sleep 0.2; stty size; echo $TERM $COLORTERM")
    assert_match(/10 40\r\nxterm-256color truecolor/, read_until(/truecolor/))
  end

  # Setting up the terminal can take longer than a small program needs.
  data("the size" => ["stty size", "10 40\r\n"], "the output" => ["echo lunch", "lunch\r\n"])
  test "a program that is quicker than our preparations loses nothing" do |(command, expected)|
    slow = Class.new(Obentou::Session) do
      private

      def expect_utf8
        sleep 0.3
        super
      end
    end
    @woken = Queue.new
    @session = slow.new(command: ["/bin/sh", "-c", command], cols: 40, rows: 10) { @woken << true }
    assert_equal expected, read_until(/never/)
  end

  test "knows the device of its terminal" do
    start("/bin/sh", "-c", "tty")
    assert_equal @session.tty.b, read_until(/never/).b.chomp # Not every tty ends its line.
  end

  test "the path of a program can have spaces" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "my (own) shell")
      File.write(path, "#!/bin/sh\necho \"<$0>\"\n", perm: 0o700)
      start(path)
      assert_match(/<.*my \(own\) shell>/, read_until(/never/))
    end
    start("echo lunch; echo bento")
    assert_match(/lunch\r\nbento/, read_until(/never/))
  end

  test "sends input and size changes" do
    start("/bin/sh")
    @session.write("stty size; echo do''ne\n")
    assert_match(/10 40/, read_until(/done/))
    @session.resize(50, 12)
    @session.write("stty size; echo fini''shed\n")
    assert_match(/12 50/, read_until(/finished/))
  end

  test "notices the end of the program" do
    start("/bin/sh", "-c", "echo bye; exit 3")
    assert_match(/bye/, read_until(/never/))
    assert_true @session.closed?
    assert_equal 3, @session.exit_status
  end

  test "does not wait for a program that still runs" do
    start("/bin/cat")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_nil @session.exit_status
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 0.9
  end

  test "writes a lot of input without blocking" do
    count = "print STDIN.read(500_000).bytesize" # Not every system has `head -c`.
    start("/bin/sh", "-c", "stty raw -echo; echo ready; sleep 0.3; '#{RbConfig.ruby}' -e '#{count}'")
    read_until(/ready/)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @session.write("x" * 500_000)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 0.2
    assert_match(/500000/, read_until(/500000/))
  end

  # Any output can ask questions, and "cat" does not read the answers.
  test "answers for a program that does not read them have a limit" do
    start("/bin/sh", "-c", "stty raw -echo; echo ready; sleep 20")
    read_until(/ready/)
    answer = ("x" * 1_000_000).freeze
    count = (Obentou::Session::INPUT_LIMIT / answer.bytesize) + 20
    count.times { @session.write(answer) }
    waiting = @session.instance_variable_get(:@waiting).bytesize
    assert_operator waiting, :<=, Obentou::Session::INPUT_LIMIT
    assert_operator waiting, :>, Obentou::Session::INPUT_LIMIT / 2
  end

  test "input that has to wait keeps its order" do
    letters = "print STDIN.read(600_000).squeeze"
    start("/bin/sh", "-c", "stty raw -echo; echo ready; sleep 0.3; '#{RbConfig.ruby}' -e '#{letters}'")
    read_until(/ready/)
    %w[a b c].each { |character| @session.write(character * 200_000) }
    assert_match(/abc/, read_until(/abc/))
  end

  test "is busy while a shell runs another program" do
    start("/bin/sh", "-i", env: { "PS1" => "ready> ", "ENV" => nil })
    read_until(/ready> /)
    assert_false @session.busy?
    @session.write("sleep 20\n")
    assert_true(eventually { @session.busy? })
    assert_include Obentou::Tmux::Processes.on(@session.tty).to_h.fetch(@session.foreground), "sleep"
    @session.write("\x03")
    assert_true(eventually { !@session.busy? })
  end

  test "is not busy without a shell, or after the end" do
    start("/bin/cat")
    assert_false @session.busy?
    @session.close
    assert_false @session.busy?
  end

  test "passes the environment and the directory" do
    start("/bin/sh", "-c", "echo $BENTO; pwd", env: { "BENTO" => "lunch" }, directory: "/")
    assert_match(%r{lunch\r\n/\r\n}, read_until(/never/))
  end

  test "knows the directory of a shell" do
    omit("this system does not tell") if Obentou::Platform.current == :bsd && !Obentou::Platform.freebsd?
    Dir.mktmpdir do |root|
      first, second = %w[弁当 b].map { |name| File.join(File.realpath(root), name).tap { |path| Dir.mkdir(path) } }
      start("/bin/sh", "-i", env: { "PS1" => "ready> ", "ENV" => nil }, directory: first)
      read_until(/ready> /)
      assert_equal [first, Encoding::UTF_8], [@session.directory, @session.directory.encoding]
      @session.write("cd '#{second}'\n")
      assert_true(eventually { @session.directory == second })
      @session.write("exit\n")
      read_until(/never/)
      assert_nil @session.directory
    end
    @session.close
    assert_nil @session.directory
  end

  test "knows no directory that was deleted" do
    omit("only Linux tells") unless Obentou::Platform.current == :linux
    Dir.mktmpdir do |root|
      start("/bin/cat", directory: Dir.mkdir(File.join(root, "a")) && File.join(root, "a"))
      Dir.rmdir(File.join(root, "a"))
      assert_nil @session.directory
    end
  end

  test "a program that was killed has the exit status that shells give it" do
    start("/bin/sh", "-c", "kill -KILL $$")
    read_until(/never/)
    assert_equal 128 + Signal.list.fetch("KILL"), @session.exit_status
  end

  # Bundler gives a program the environment that it had itself in the
  # beginning, so changes of ENV in this process would prove nothing.
  test "the size of another terminal does not reach the program" do
    foreign = { "COLUMNS" => "7", "LINES" => "3", "BENTO" => "lunch" }
    assert_equal({ "BENTO" => "lunch" }, variables_of_program(foreign))
    configured = variables_of_program(foreign, env: { "COLUMNS" => "99" })
    assert_equal({ "BENTO" => "lunch", "COLUMNS" => "99" }, configured)
  end

  test "chooses a locale with UTF-8 when no variable has one" do
    locale = ->(*values) { variables_of_program(%w[LANG LC_ALL LC_CTYPE].zip(values).to_h)["LANG"] }
    assert_equal "en_US.UTF-8", locale.call("", "", "")
    assert_equal "en_US.UTF-8", locale.call(nil, nil, nil)
    assert_equal "", locale.call("", "C", "")
    assert_equal "de_DE.UTF-8", locale.call("de_DE.UTF-8", "", "")
  end

  test "the variables of another terminal do not reach the program" do
    foreign = %w[TMUX TMUX_PANE STY WINDOW WINDOWID VTE_VERSION KITTY_WINDOW_ID KITTY_PID KITTY_PUBLIC_KEY
                 KITTY_LISTEN_ON ITERM_SESSION_ID ITERM_PROFILE LC_TERMINAL LC_TERMINAL_VERSION TERM_SESSION_ID
                 WEZTERM_PANE WEZTERM_UNIX_SOCKET ALACRITTY_WINDOW_ID ALACRITTY_SOCKET GHOSTTY_RESOURCES_DIR TERMCAP
                 KONSOLE_VERSION XTERM_VERSION GNOME_TERMINAL_SCREEN GNOME_TERMINAL_SERVICE COLORFGBG ZELLIJ
                 INSIDE_EMACS NVIM VIM_TERMINAL WT_SESSION TILIX_ID TERMINATOR_UUID KITTY_INSTALLATION_DIR
                 KITTY_SHELL_INTEGRATION GHOSTTY_BIN_DIR GHOSTTY_SHELL_FEATURES GHOSTTY_SHELL_INTEGRATION_XDG_DIR
                 WEZTERM_EXECUTABLE WEZTERM_EXECUTABLE_DIR WEZTERM_CONFIG_FILE WEZTERM_CONFIG_DIR KONSOLE_DBUS_SERVICE
                 KONSOLE_DBUS_SESSION KONSOLE_DBUS_WINDOW KONSOLE_PROFILE_NAME TERM_FEATURES ZELLIJ_SESSION_NAME
                 ZELLIJ_PANE_ID ALACRITTY_LOG WT_PROFILE_ID TERMINAL_EMULATOR ZED_TERM VSCODE_INJECTION
                 WARP_HONOR_PS1 WARP_IS_LOCAL_SHELL_SESSION TABBY_CONFIG_DIRECTORY]
    variables = variables_of_program({ "BENTO" => "lunch", **foreign.to_h { |name| [name, "x"] } })
    assert_equal({ "BENTO" => "lunch" }, variables)
    start("/bin/sh", "-c", "echo $TMUX", env: { "TMUX" => "mine" })
    assert_match(/mine/, read_until(/never/))
    configured = { "KITTY_INSTALLATION_DIR" => "/k", "WT_PROFILE_ID" => "1" }
    assert_equal configured, variables_of_program(configured.transform_values { "x" }, env: configured)
  end

  test "backspace deletes a whole character while a program reads a line" do
    omit("this system has no flag for UTF-8 input") unless utf8_flag?
    start("/bin/sh", "-c", "read line; echo \"<$line>\"")
    @session.write("aé弁\x7F\x7Fb\n")
    assert_match(/<ab>/, read_until(/<.*>/m))
  end

  # On Linux, "sleep 60 &" keeps the terminal open after the shell has ended.
  # BSD and macOS take it away, so here this process keeps it open.
  test "ends with its program when another one still has the terminal" do
    held = Class.new(Obentou::Session) do
      attr_reader :terminal

      private

      def spawn(command, *)
        @reading, @terminal = PTY.open
        @writing_end = @reading.dup
        @pid = Process.spawn(*command, in: @terminal, out: @terminal, err: @terminal)
        @waiter = Process.detach(@pid)
      end
    end
    @woken = Queue.new
    command = ["/bin/sh", "-c", "sleep 0.2; echo lunch; exit 3"]
    @session = held.new(command:, cols: 40, rows: 10) { @woken << true }
    assert_equal "lunch\r\n", read_until(/never/)
    assert_equal 3, @session.exit_status
  ensure
    @session&.terminal&.close
  end

  test "leaves no thread or file open" do
    open = -> { Thread.list + ObjectSpace.each_object(IO).reject(&:closed?) }
    before = open.call
    start("/bin/sh", "-c", "read line")
    assert_not_empty open.call - before
    @session.close
    200.times { (open.call - before).empty? ? break : sleep(0.01) }
    assert_empty open.call - before
    assert_nothing_raised { @session.close }
  end

  data("missing" => "/no/such/shell", "no program" => __FILE__, "a directory" => "/")
  test "without a shell that works, the login shell is another one" do |shell|
    before = ENV.fetch("SHELL", nil)
    ENV["SHELL"] = shell
    program = Obentou::Session.login_shell.first.first
    assert_not_equal shell, program
    assert_true File.executable?(program)
  ensure
    ENV["SHELL"] = before
  end

  data(
    "a variable with an equals sign" => [["/bin/cat"], { "A=B" => "x" }],
    "a NUL byte in a variable" => [["/bin/cat"], { "A" => "x\0" }],
    "a NUL byte in the command" => [["/bin/cat", "\0"], {}],
    "a first word of three" => [[%w[/bin/cat cat cat]], {}], "an array as an argument" => [["/bin/cat", ["-u"]], {}]
  )
  test "reports a program that cannot be run" do |(command, env)|
    error = assert_raise(Obentou::Error) { start(*command, env:) }
    assert_match(%r{\Acannot run /bin/cat: .}, error.message)
  end

  test "reports a program that does not exist" do
    assert_raise(Obentou::Error) { start("/no/such/program") }
  end

  private

  def eventually
    200.times { yield ? (return true) : sleep(0.02) }
    false
  end

  def utf8_flag? = PTY.open { |_, terminal| IO.popen(%w[stty -a], in: terminal, &:read) }.include?("iutf8")

  # Which of these variables a program gets when this process has them. The
  # others stay unknown: a failure must not show the secrets among them.
  def variables_of_program(variables, env: {})
    script = <<~RUBY
      session = Obentou::Session.new(command: ["/usr/bin/env"], cols: 40, rows: 10, env: #{env.inspect})
      output = +""
      200.times { session.closed? ? break : sleep(0.05) }
      while (chunk = session.take) do output << chunk end
      output.each_line(chomp: true) { |line| puts line if ARGV.include?(line[/^\\w+/]) }
      session.close
    RUBY
    output_of_ruby(script, *variables.keys, **variables).lines(chomp: true).to_h { |line| line.split("=", 2) }
  end

  # Runs a script in a process with these variables, without Bundler.
  def output_of_ruby(script, *arguments, **variables)
    library = File.expand_path("../../lib", __dir__)
    command = [variables, RbConfig.ruby, "-I", library, "-r", "obentou", "-e", script, *arguments]
    run = -> { IO.popen(command, &:read) }
    defined?(Bundler) ? Bundler.with_unbundled_env(&run) : run.call
  end
end
