# frozen_string_literal: true

require "test_helper"

class TmuxPlacesTest < Test::Unit::TestCase
  Places = Obentou::App::TmuxPlaces

  # Answers like tmux.
  class FakeClient
    attr_reader :calls

    def initialize(output)
      @output = output
      @calls = []
    end

    def session = "work"
    def pane = "%3"
    def tty = "/dev/ttys003"

    def run(*arguments)
      @calls << arguments
      @output
    end
  end

  # +place+ has the numbers of panes, of the window and of the pane.
  def row(ids, activity, place, *texts)
    "#{ids} #{activity} 1 #{place} #{texts.map { |text| text.gsub(%r{[^\w/]}) { |sign| "\\#{sign}" } }.join(" ")}"
  end

  def entries(*rows)
    @client = FakeClient.new("#{rows.join("\n")}\n")
    Places.panes(@client)
  end

  test "has a row for every window, and for each pane when there are several" do
    found = entries(row("$0 @1 %1", 5, "1 1 0", "work", "editor", "vim", "#{Dir.home}/src"),
                    row("$0 @2 %3", 5, "2 2 0", "work", "logs", "tail", "/var"),
                    row("$0 @2 %4", 5, "2 2 1", "work", "logs", "zsh", "/"))
    assert_equal ["work  1: editor  vim  ~/src", "work  2: logs", "work  2.0: logs  tail  /var",
                  "work  2.1: logs  zsh  /"], found.map(&:text)
    assert_equal [nil, "2 panes, current", "current", nil], found.map(&:note)
    assert_equal ["$0:@1.%1", "$0:@2", "$0:@2.%3", "$0:@2.%4"], found.map(&:value)
  end

  test "has the sessions that were used last first" do
    found = entries(row("$0 @1 %1", 5, "1 0 0", "old", "a", "b", "/"),
                    row("$1 @2 %2", 9, "1 0 0", "new", "c", "d", "/"),
                    row("$1 @3 %5", 9, "1 1 0", "new", "e", "f", "/"),
                    row("$2 @4 %3", 1, "1 0 0", "work", "g", "h", "/"))
    assert_equal ["work  0: g  h  /", "new  0: c  d  /", "new  1: e  f  /", "old  0: a  b  /"], found.map(&:text)
  end

  test "a program that is also the name of its window is there once" do
    assert_equal ["work  0: vim  /"], entries(row("$0 @1 %1", 5, "1 0 0", "work", "vim", "vim", "/")).map(&:text)
  end

  test "names can have anything" do
    found = entries(row("$0 @1 %1", 5, "1 0 0", "a:b.c\td  e", "\e[31m%9 $7", "x", "/a\x1Fb"), "nonsense", "%7 a",
                    row("$x @1 %1", 5, "1 0 0", "work", "vim", "vim", "/"))
    assert_equal([["a:b.c d  e  0: [31m%9 $7  x  /a b", "$0:@1.%1"]], found.map { |entry| [entry.text, entry.value] })
  end

  # What tmux 3.4 prints for control characters, and what looks like it.
  test "a name can look like a separator" do
    names = ["a\\037b", "\\ c\\", "$0 @1 %7 5 1 1 0 0 a b c /", "/x|y  z"]
    assert_equal ["#{names[0]}  0: #{names[1]}  #{names[2]}  /x|y  z"],
                 entries(row("$0 @1 %1", 5, "1 0 0", *names)).map(&:text)
  end

  # The name of a directory can have line breaks, and older versions print them.
  test "a directory cannot add a row" do
    found = entries(row("$0 @1 %1", 5, "1 0 0", "a", "b", "c", "/d\n$0 @1 %7 5 1 1 0 0 a b c /"))
    assert_equal([["a  0: b  c  /d", "$0:@1.%1"]], found.map { |entry| [entry.text, entry.value] })
  end

  test "has the sessions of a server" do
    server = FakeClient.new("$0 5 1 0 a b\n$3 9 2 1 c:d\nnonsense\n")
    found = Places.sessions(server)
    assert_equal([["c:d", "2 windows, attached"], ["a b", "1 window"]], found.map { |entry| [entry.text, entry.note] })
    assert_equal([["$3", "c:d"], ["$0", "a b"]], found.map { |entry| entry.value.deconstruct_keys(nil).values })
  end

  test "knows when nothing answers" do
    client = FakeClient.new(nil)
    assert_equal [nil, nil], [Places.panes(client), Places.sessions(client)]
  end

  # -- What is typed into a shell ----------------------------------------

  data("a name" => ["work", "tmux attach-session -t '=work'"],
       "spaces" => ["a  b", "tmux attach-session -t '=a  b'"],
       "quotes" => ["it's (x) \"y\" !z", "tmux attach-session -t '=it'\\''s (x) \"y\" !z'"],
       "a backslash" => ["a\\", "tmux attach-session -t '=a'\\\\''"],
       "a dot" => ["a.b", "tmux attach-session -t '=a.b:'"],
       "a number" => ["$7", "tmux attach-session -t '$4'"],
       "a variable" => ["a$b", "tmux attach-session -t '$4'"],
       "a colon" => ["a:b", "tmux attach-session -t '$4'"])
  test "attaches to the session with" do |(name, command)|
    session = Places::Session.new(id: "$4", name:)
    assert_equal command, session.attach_command(%w[-L default])
  end

  test "attaches on another server" do
    session = Places::Session.new(id: "$4", name: "a")
    assert_equal "tmux '-S' '/tmp/a b' attach-session -t '=a'", session.attach_command(["-S", "/tmp/a b"])
  end
end
