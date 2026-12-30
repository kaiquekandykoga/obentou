# frozen_string_literal: true

require "app_tmux_helpers"

# Windows with tmux that close, and those that open after them.
class AppTmuxClosingTest < Test::Unit::TestCase
  include AppTmuxHelpers

  QUESTION = /\AAttach to the tmux session "work" again\?/

  # -- Quitting ----------------------------------------------------------

  data("the alternate screen" => true, "the only screen" => false)
  test "closes a window with tmux without a question on" do |alternate|
    without_alternate_screen unless alternate
    asked = false
    run_in_tmux do |terminal|
      @app.define_singleton_method(:ask) do |*|
        asked = true
        terminal.quit
      end
      [[-> { pane_ready? }, -> { end_window }]]
    end
    assert_false asked
    assert_equal "work", tmux("list-sessions", "-F", "\#{session_name}").chomp
  end

  test "asks before it closes another program that uses the full screen" do
    asked = nil
    run_shell do |terminal|
      [[-> { terminal.text.include?("ready>") }, -> { terminal.send_text("sh -c 'printf \"\\033[?1049h\"; cat'\n") }],
       [-> { @app.terminal.alternate? && session.busy? }, -> { end_window }],
       [-> { @app.instance_variable_get(:@input).asks?(:quit) }, lambda {
         asked = bar
         end_window
       }]]
    end
    assert_match(/\AA program is still running/, asked.to_s)
  end

  # -- Attaching again ---------------------------------------------------

  data("the alternate screen" => true, "the only screen" => false)
  test "attaches again to the session of the last window on" do |alternate|
    without_alternate_screen unless alternate
    run_in_tmux(saved_state:) { |terminal| [[-> { pane_ready? }, -> { terminal.quit }]] }
    state = saved
    assert_equal "work", state.tmux&.session
    # FreeBSD shows the path of the socket instead of the arguments.
    assert_include [@socket, ["-S", File.join(@root, "tmux-#{Process.uid}", @socket.last)]], state.tmux.socket
    saved_state.write(state)
    question = attached = text = nil
    run_shell(saved_state:) do |terminal|
      [[-> { offered? }, lambda {
        question = bar
        text = terminal.text
        deliver(key_event(RETURN))
      }], [-> { clients == ["work"] }, lambda {
        attached = true
        terminal.quit
      }]]
    end
    assert_match QUESTION, question.to_s
    assert_include text, "pane>"
    assert_true attached
  end

  # What is typed before the prompt waits in the terminal.
  test "attaches in a shell that starts slowly" do
    leave_session
    attached = false
    run_shell("/bin/sh", "-c", "sleep 1; exec /bin/sh -i", saved_state:) do |terminal|
      [[-> { offered? }, -> { deliver(key_event(RETURN)) }],
       [-> { clients == ["work"] }, lambda {
         attached = true
         terminal.quit
       }]]
    end
    assert_true attached
  end

  test "whoever types does not attach, and loses no key" do
    leave_session
    text = nil
    run_shell(saved_state:) do |terminal|
      [[-> { offered? && terminal.text.include?("ready>") }, lambda {
        deliver(*typed("echo bento"))
        deliver(key_event(RETURN))
      }], [-> { terminal.text.match?(/^bento$/) }, lambda {
        text = [terminal.text, bar]
        terminal.quit
      }]]
    end
    assert_match(/ready> echo bento\nbento\n/, text&.first.to_s)
    assert_equal ["", []], [text.last, clients]
  end

  data("the session is gone" => :gone, "the user has begun to type" => :typed, "it is not wanted" => :unwanted)
  test "does not offer it when" do |reason|
    leave_session
    tmux("kill-server") if reason == :gone
    offered = nil
    configure = ->(config) { config.restore_session(false) if reason == :unwanted }
    run_shell(saved_state:, configure:) do |terminal|
      terminal.send_text("a") if reason == :typed
      [[-> { idle? && terminal.text.include?("ready>") }, lambda {
        offered = offered?
        terminal.quit
      }]]
    end
    assert_false offered
  end

  test "remembers no session that the user has left" do
    run_in_tmux(saved_state:) do |terminal|
      [[-> { pane_ready? }, -> { tmux("detach-client", "-s", "work") }],
       [-> { !@app.terminal.alternate? && !session.busy? }, -> { terminal.quit }]]
    end
    assert_nil saved.tmux
  end

  # -- Commands ----------------------------------------------------------

  test "hooks hear of the commands in a pane" do
    heard = []
    run_app("/bin/sh", "-c", "printf '\\033[?1049h\\033]8133;C;%%3;make%%20all;/\\a\\033]8133;D;%%3;2\\a'") do |config|
      %i[command_started command_finished].each do |name|
        config.on(name) { |_, command| heard << [name, command.class, command.text, command.pane] }
      end
      config.on(:exit) { |terminal| heard << terminal.last_command.exit_status }
    end
    assert_equal [[:command_started, Obentou::Api::Command, "make all", "%3"],
                  [:command_finished, Obentou::Api::Command, "make all", "%3"], 2], heard
  end
end
