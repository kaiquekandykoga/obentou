# frozen_string_literal: true

require "test_helper"

class TmuxCheckTest < Test::Unit::TestCase
  ALL = "bpaste,ccolour,clipboard,cstyle,extkeys,focus,hyperlinks,osc7,overline,progressbar,RGB,strikethrough,sync," \
        "title,usstyle"
  GOOD = {
    "-V" => "tmux 3.8\n", "display-message" => "3.8\n", "extended-keys" => "on\n", "allow-passthrough" => "on\n",
    "update-environment" => "DISPLAY\nOBENTOU_SOCKET\n", "list-clients" => "xterm-256color #{ALL}\n"
  }.freeze

  QUESTIONS = %w[-V display-message show-options list-clients].freeze

  # Answers from a table, and accepts only questions.
  FakeServer = Struct.new(:answers) do
    def run(*arguments)
      raise "not a question: #{arguments}" unless QUESTIONS.include?(arguments[0])

      answers[arguments[0] == "show-options" ? arguments.last : arguments[0]]
    end
  end

  def check(server, pane: nil)
    [].tap { |lines| Obentou::Tmux::Check.new(server, pane).run { |state, detail| lines << [state, detail] } }
  end

  def check_with(pane: nil, **changes) = check(FakeServer.new(GOOD.merge(changes.transform_keys(&:to_s))), pane:)

  test "tmux is not needed" do
    assert_equal [["optional", "not found"]], check(nil)
  end

  test "is content" do
    assert_equal ["ok"], check_with.map(&:first).uniq
    assert_equal ["ok", "3.8"], check_with.first
    assert_equal check_with, check_with(pane: "%1")
  end

  data(
    "extended-keys" => [{ "extended-keys" => "off\n" }, "extended-keys"],
    "allow-passthrough" => [{ "allow-passthrough" => "off\n" }, "allow-passthrough"],
    "update-environment" => [{ "update-environment" => "DISPLAY\n" }, "update-environment"],
    "terminal-features" => [{ "list-clients" => "xterm-256color #{ALL.sub("extkeys,", "")}\n" }, "extkeys"]
  )
  test "a problem names the line for the configuration" do |(changes, word)|
    problems = check(FakeServer.new(GOOD.merge(changes))).reject { |state,| state == "ok" }
    assert_equal ["check"], problems.map(&:first)
    assert_include problems[0][1], word
    assert_include problems[0][1], Obentou::Tmux::Configuration::SETTINGS.fetch(data_label)
  end

  data("3.2a" => "check", "2.9" => "check", "3.3" => "ok", "3.10" => "ok", "next-3.9" => "ok", "openbsd-7.8" => "ok",
       "master" => "ok")
  test "warns of an old version" do |state|
    assert_equal state, check_with("display-message": "#{data_label}\n")[0][0]
  end

  data("3.3a" => true, "3.4" => true, "next-3.4" => true, "3.5" => false, "3.5a" => false, "3.10" => false,
       "next-3.9" => false, "openbsd-7.8" => false)
  test "does not want keys that an old version would lose" do |old|
    version = "#{data_label}\n"
    off = check_with("display-message": version, "extended-keys": "off\n")[1]
    on = check_with("display-message": version, "extended-keys": "on\n")[1]
    assert_equal old ? %w[optional check] : %w[check ok], [off[0], on[0]]
    assert_equal old, off[1].include?("needs tmux 3.5")
    assert_equal !old, off[1].include?("set -sq extended-keys on")
    assert_not_include on[1], "set -sq"
  end

  test "wants only the features that the version knows" do
    changes = { "display-message": "3.6\n", "list-clients": "xterm-256color #{ALL.sub("progressbar,", "")}\n" }
    assert_equal ["ok"], check_with(**changes).map(&:first).uniq
  end

  test "leaves the features of other terminals alone" do
    assert_equal ["ok"], check_with("list-clients": "screen 256\n").map(&:first).uniq
  end

  test "says when no server runs" do
    lines = check(FakeServer.new({ "-V" => "tmux 3.8\n" }))
    assert_equal [["ok", "3.8"], ["optional", "no server runs: its settings are not checked"]], lines
  end

  test "survives a tmux that does not answer" do
    assert_equal [["check", "does not answer"]], check(FakeServer.new({}))
  end
end
