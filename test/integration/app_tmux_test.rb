# frozen_string_literal: true

require "app_tmux_helpers"

# What the keys for the window do while tmux runs in it.
class AppTmuxTest < Test::Unit::TestCase
  include AppTmuxHelpers

  # -- Actions -----------------------------------------------------------

  data("the alternate screen" => true, "the only screen" => false)
  test "searches with tmux, and what is typed goes there, on" do |alternate|
    without_alternate_screen unless alternate
    states = []
    run_in_tmux do |terminal|
      [[-> { pane_ready? }, -> { terminal.send_text("echo bento; echo lunch\n") }],
       [-> { shows?("lunch\npane>") }, -> { terminal.search }],
       [-> { terminal.text.include?("(search up)") }, lambda {
         terminal.search # Once more is no harm.
         deliver(*typed("bento"))
       }],
       [-> { state("\#{pane_in_mode} \#{search_present}") == "1 1" }, lambda {
         states << @app.instance_variable_get(:@input).dialog << shows?("pane> bento")
         terminal.quit
       }]]
    end
    assert_equal [nil, false], states
  end

  test "clears the pane and its history" do
    text = nil
    run_in_tmux do |terminal|
      [[-> { pane_ready? }, lambda {
        terminal.send_text("for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do echo n$i; done\n")
      }],
       [-> { shows?("n14\npane>") && state("\#{history_size}").to_i.positive? }, -> { terminal.clear }],
       [-> { idle? && state("\#{history_size}") == "0" && pane_text.strip == "pane>" }, lambda {
         text = terminal.text
         terminal.quit
       }]]
    end
    assert_equal "pane>", text.to_s.strip
  end

  test "clearing sends nothing to a program in the pane" do
    text = nil
    run_in_tmux do |terminal|
      count = "i=0; while [ $i -lt 30 ]; do i=$((i+1)); echo n$i; done"
      [[-> { pane_ready? }, -> { terminal.send_text("#{BASH} -c '#{count}; cat -v'\n") }],
       [-> { shows?("n30") && state("\#{history_size}").to_i.positive? }, -> { terminal.clear }],
       [-> { idle? && state("\#{history_size}") == "0" }, -> { terminal.send_text("end\n") }],
       [-> { shows?("end\nend") }, lambda {
         text = pane_text
         terminal.quit
       }]]
    end
    assert_not_include text.to_s, "^L"
    assert_include text, "n30"
  end

  test "goes from prompt to prompt in the pane" do
    omit("this tmux knows no prompts") unless knows_prompts?
    places = []
    look = -> { places << state("\#{pane_in_mode} \#{copy_cursor_line}") }
    run_in_tmux do |terminal|
      [[-> { pane_ready? }, -> { terminal.send_text("PS1='\\[\\e]133;A\\a\\]m> '; clear\n") }],
       [-> { pane_text.strip == "m>" }, -> { terminal.send_text("echo one\necho two\n") }],
       [-> { shows?("two\nm>") }, -> { terminal.previous_prompt }],
       [-> { idle? }, -> { look.call && terminal.previous_prompt }],
       [-> { idle? }, -> { look.call && terminal.next_prompt }],
       [-> { idle? }, -> { look.call && 2.times { terminal.next_prompt } }],
       [-> { idle? }, -> { look.call && terminal.quit }]]
    end
    assert_equal(["1 m> echo two", "1 m> echo one", "1 m> echo two", "0"],
                 places.map { |place| place.sub(%r{ +\[\d+/\d+\]\z}, "").strip }) # Older versions add the position.
  end

  test "another program that uses the full screen gets what it always got" do
    bars = []
    run_app("/bin/sh", "-c", "printf '\\033[?1049hbento'; exec cat") do |config|
      config.on(:start) do |terminal|
        script(terminal, [-> { @app.terminal.alternate? }, -> { terminal.search }],
               [-> { idle? }, lambda {
                 bars << bar
                 terminal.search # The search goes on, and nobody asks tmux.
                 bars << idle?
                 terminal.quit
               }])
      end
    end
    assert_match(/\AFind: /, bars.first.to_s)
    assert_true bars.last
  end

  test "searches itself when tmux refuses" do
    text = nil
    without_method(Obentou::App::PaneActions, :search) do
      run_in_tmux do |terminal|
        [[-> { pane_ready? }, -> { terminal.search }],
         [-> { idle? }, lambda {
           text = bar
           terminal.quit
         }]]
      end
    end
    assert_match(/\AFind: /, text.to_s)
  end

  # -- The list ----------------------------------------------------------

  test "goes to another session, window and pane" do
    bars = []
    place = nil
    run_in_tmux do |terminal|
      [[-> { pane_ready? && state("\#{pane_current_command}") == "bash" }, lambda {
        tmux("new-session", "-d", "-s", "a b:c", "-n", "x", "/bin/cat")
        tmux("new-window", "-d", "-t", "$1:", "-n", "it's\#{pane_id}", "/bin/cat")
        tmux("split-window", "-d", "-t", "$1:it's", "/bin/cat")
        terminal.tmux_sessions
      }], [-> { !view.list.empty? }, lambda {
        bars << bar << view.list.first
        # What the program of a pane is called depends on the system, and on the moment.
        deliver(*typed("it's 1.1"))
        deliver(key_event(RETURN))
      }], [-> { state("\#{session_id}") == "$1" }, lambda {
        place = state("\#{session_id} \#{window_index} \#{pane_index}")
        terminal.quit
      }]]
    end
    assert_match(/\Atmux: .*5 of 5/, bars.first)
    assert_match(%r{\Awork  0: (?:\S+  )?bash  [~/]}, bars[1].first)
    assert_equal ["current", :chosen], bars[1].last(2)
    assert_equal "$1 1 1", place
  end

  data("a name" => "work", "a dot" => "a.b", "quotes" => "it's $(x) 100% \"!\"", "a backslash" => "a\\",
       "a number" => "$7", "a variable" => "a$HOME")
  test "the shell attaches to a session with" do |name|
    @socket = ["-L", "default"]
    tmux("-f", @config, "new-session", "-d", "-s", "other")
    tmux("new-session", "-d", "-s", name)
    session = nil
    name = tmux("list-sessions", "-F", "\#{session_name}").lines(chomp: true).reject { |known| known == "other" }.first
    run_shell do |terminal|
      [[-> { terminal.text.include?("ready>") }, lambda {
        terminal.send_text("half") # It must not become a part of the command.
        terminal.tmux_sessions
      }], [-> { !view.list.empty? }, lambda {
        deliver(*typed(name))
        deliver(key_event(RETURN))
      }], [-> { !clients.empty? }, lambda {
        session = clients.first
        terminal.quit
      }]]
    end
    assert_equal name, session
  end

  test "says why there is no list" do
    texts = []
    run_shell do |terminal|
      [[-> { terminal.text.include?("ready>") }, -> { terminal.tmux_sessions }],
       [-> { terminal.text.include?("no tmux server") }, -> { terminal.send_text("cat\n") }],
       [-> { session.busy? }, -> { terminal.tmux_sessions }],
       [-> { terminal.text.include?("a shell has") }, lambda {
         texts << terminal.text.split.join(" ")
         terminal.quit
       }]]
    end
    assert_match(/obentou: no tmux server is running .*obentou: a shell has to wait at its prompt/, texts.first)
  end

  test "all shells read a name as it is" do
    session = Obentou::App::TmuxPlaces::Session.new(id: "$1", name: name = "it's `y` \"!z\" \\ * ~ \\' 弁")
    words = session.attach_command(["-S", socket = "/tmp/a\\b $(x) $y"]).delete_prefix("tmux ")
    %w[sh bash zsh fish dash ksh].each do |shell|
      output = IO.popen([shell, "-c", "printf '%s\n' #{words}"], &:read)
      assert_equal ["-S", socket, "attach-session", "-t", "=#{name}"], output.lines(chomp: true), shell
    rescue Errno::ENOENT
      next # Not every system has all of them.
    end
  end
end
