# frozen_string_literal: true

require "test_helper"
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

  test "reports a program that does not exist" do
    assert_raise(Obentou::Error) { start("/no/such/program") }
  end
end
