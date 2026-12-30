# frozen_string_literal: true

require "test_helper"

class PaneActionsTest < Test::Unit::TestCase
  # Answers with what the test expects, and remembers the questions.
  class FakeClient
    attr_reader :calls

    def initialize(*answers)
      @answers = answers
      @calls = []
    end

    def pane = "%3"
    def tty = "/dev/ttys003"

    def run(*arguments)
      @calls << arguments.join(" ")
      @answers.shift
    end
  end

  def perform(action, *answers, leader: nil)
    @client = FakeClient.new(*answers)
    Obentou::App::PaneActions.new(@client, foreground: ->(tty) { leader if tty == "/dev/ttys009" }).run(action)
  end

  data("now" => ["bind C-r { send-keys -X search-backward-incremental -- \"%%\" }", "-- "],
       "before 3.6" => ["bind C-r { send-keys -X search-backward-incremental \"%%\" }", ""])
  test "searches with the prompt of tmux" do |(keys, separator)|
    assert_true perform(:search, keys, "")
    assert_equal "copy-mode -t %3 ; command-prompt -b -i -t /dev/ttys003 -I \#{pane_search_string} -T search " \
                 "-p (search up) send-keys -X search-backward-incremental #{separator}\"%%\"", @client.calls.last
  end

  test "says when tmux refuses" do
    %i[search clear previous_prompt next_prompt].each { |action| assert_false perform(action), action }
  end

  data("a shell" => "-zsh", "with its path" => "/bin/bash -l", "with long options" => "bash --norc -i")
  test "clears the screen of" do |leader|
    assert_true perform(:clear, "0 0 1 /dev/ttys009", "", "3 0", "", leader:)
    assert_equal ["clear-history -t %3 ; send-keys -t %3 C-l", "clear-history -t %3"], @client.calls.values_at(1, -1)
  end

  data("vim" => ["0 0 1 /dev/ttys009", "vim"], "a script" => ["0 0 1 /dev/ttys009", "/bin/bash ./a.sh"],
       "a command" => ["0 0 1 /dev/ttys009", "bash -c read"], "several options" => ["0 0 1 /dev/ttys009", "bash -lc a"],
       "a shell without an editor" => ["0 0 1 /dev/ttys009", "dash"], "nothing" => ["0 0 1 /dev/ttys009", nil],
       "a full screen" => ["1 0 1 /dev/ttys009", "zsh"], "copy mode" => ["0 1 1 /dev/ttys009", "zsh"])
  test "clears only the history of" do |(state, leader)|
    assert_true perform(:clear, state, "", leader:)
    assert_equal "clear-history -t %3", @client.calls.last
    assert_equal 2, @client.calls.size
  end

  test "goes to a prompt" do
    assert_true perform(:previous_prompt, "0\n", "0 5\n3 0\n")
    assert_match(/\Acopy-mode -t %3 ; .* ; send-keys -X -t %3 previous-prompt ; /, @client.calls.last)
    assert_true perform(:next_prompt, "1\n", "9 5\n3 0\n")
    assert_match(/ ; send-keys -X -t %3 next-prompt ; /, @client.calls.last)
  end

  test "leaves copy mode when there is no other prompt" do
    assert_true perform(:previous_prompt, "0\n", "0 5\n0 5\n", "")
    assert_equal "send-keys -X -t %3 cancel", @client.calls.last
    assert_true perform(:previous_prompt, "1\n", "4 5\n4 5\n")
    assert_equal 2, @client.calls.size
    assert_true perform(:next_prompt, "1\n", "4 5\n4 5\n", "")
    assert_equal "send-keys -X -t %3 cancel", @client.calls.last
    assert_true perform(:next_prompt, "0\n")
    assert_equal 1, @client.calls.size
  end
end
