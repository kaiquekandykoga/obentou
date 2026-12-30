# frozen_string_literal: true

require "test_helper"

class TmuxSubprocessTest < Test::Unit::TestCase
  def output(*command, **) = Obentou::Tmux::Subprocess.output(command, **)

  test "returns the output" do
    assert_equal "a é\n", output("/bin/sh", "-c", "echo 'a é'")
    assert_equal Encoding::UTF_8, output("/bin/sh", "-c", "echo x").encoding
    assert_true output("/bin/sh", "-c", "printf '\\377'").valid_encoding?
  end

  test "the program reads nothing, and does not know our tmux or our Bundler" do
    assert_equal "", output("/bin/cat")
    before = ENV.to_h.slice("TMUX", "TMUX_PANE")
    ENV.update("TMUX" => "x", "TMUX_PANE" => "%1")
    assert_equal "[][][]\n", output("/bin/sh", "-c", "echo \"[$TMUX][$TMUX_PANE][$BUNDLE_BIN_PATH]\"")
  ensure
    ENV.update("TMUX" => nil, "TMUX_PANE" => nil, **before)
  end

  data("a failure" => ["/bin/sh", "-c", "echo x; exit 1"], "no program" => ["/nope"], "no text" => ["/bin/echo", "\0"],
       "too much" => ["/bin/sh", "-c", "yes"])
  test "returns nothing for" do |command|
    assert_nil output(*command)
  end

  data("silent" => "sleep 20", "without an output" => "exec >&-; sleep 20",
       "talkative" => "while :; do sleep 0.01; echo; done")
  test "ends a program that takes too long" do |script|
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_nil output("/bin/sh", "-c", "exec 2>&1; #{script}", limit: 0.2)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
    assert_raise(Errno::ECHILD) { Process.wait(-1, Process::WNOHANG) }
  end
end
