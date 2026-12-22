# frozen_string_literal: true

require "test_helper"
require "pty"
require "rbconfig"
require "timeout"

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

  test "passes the environment and the directory" do
    start("/bin/sh", "-c", "echo $BENTO; pwd", env: { "BENTO" => "lunch" }, directory: "/")
    assert_match(%r{lunch\r\n/\r\n}, read_until(/never/))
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
                 WEZTERM_PANE WEZTERM_UNIX_SOCKET ALACRITTY_WINDOW_ID ALACRITTY_SOCKET GHOSTTY_RESOURCES_DIR TERMCAP]
    variables = variables_of_program({ "BENTO" => "lunch", **foreign.to_h { |name| [name, "x"] } })
    assert_equal({ "BENTO" => "lunch" }, variables)
    start("/bin/sh", "-c", "echo $TMUX", env: { "TMUX" => "mine" })
    assert_match(/mine/, read_until(/never/))
  end

  test "backspace deletes a whole character while a program reads a line" do
    omit("this system has no flag for UTF-8 input") unless utf8_flag?
    start("/bin/sh", "-c", "read line; echo \"<$line>\"")
    @session.write("aé弁\x7F\x7Fb\n")
    assert_match(/<ab>/, read_until(/<.*>/m))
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
