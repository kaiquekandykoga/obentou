# frozen_string_literal: true

require "test_helper"

class HintsTest < Test::Unit::TestCase
  include TerminalHelpers

  Hints = Obentou::Input::Hints

  def hints(text, cols: 80, rows: 6, patterns: [], scroll: 0, **)
    @terminal = build_terminal(cols:, rows:, **)
    @terminal.feed(text)
    @terminal.screen.scroll_viewport(scroll)
    Hints.new(@terminal.screen, patterns:)
  end

  def found(text, **) = hints(text, **).all.map { |hint| [hint.kind, hint.text] }

  data(
    "an address" => ["see https://e.com/a_(b), ok", [[:link, "https://e.com/a_(b)"]]],
    "a hyperlink" => ["\e]8;;https://e.com/x\amy link\e]8;;\a", [[:link, "https://e.com/x"]]],
    "a hyperlink with its address" => ["\e]8;;https://e.com/x\ahttps://e.com\e]8;;\a", [[:link, "https://e.com/x"]]],
    "an unsafe hyperlink" => ["\e]8;;javascript:x\aclick\e]8;;\a", []],
    "an absolute path" => ["in /usr/lib/x.rb.", [[:path, "/usr/lib/x.rb"]]],
    "a path from home" => ["(~/notes/a-b.md)", [[:path, "~/notes/a-b.md"]]],
    "a relative path" => ["lib/obentou/app.rb:12:in 'x'", [[:path, "lib/obentou/app.rb:12"]]],
    "a line and a column" => ["./a.rb:12:5: C: x", [[:path, "./a.rb:12:5"]]],
    "a file with a line" => ["Gemfile.lock:7 x", [[:path, "Gemfile.lock:7"]]],
    "a path of an option" => ["--file=/etc/hosts", [[:path, "/etc/hosts"]]],
    "a path with other letters" => ["\"弁当/é.txt\"", [[:path, "弁当/é.txt"]]],
    "a path that begins with a variable" => ["cat $HOME/.zshrc", [[:path, "$HOME/.zshrc"]]],
    "a path that begins with a variable in braces" => ["ls ${HOME}/x", [[:path, "${HOME}/x"]]],
    "variables in a path" => ["/home/$USER/${dir_2}s/$x.rb:3:1.", [[:path, "/home/$USER/${dir_2}s/$x.rb:3:1"]]],
    "a path between variables" => ["PATH=$HOME/bin:$PATH", [[:path, "$HOME/bin"]]],
    "a variable that is no path" => ["$HOME ${HOME} $5 $ $$ ${} ${HOME $", []],
    "a price" => ["$5/month", [[:path, "5/month"]]],
    "a directory" => ["../lib/ x", [[:path, "../lib/"]]],
    "no path" => ["1/2 / 12/23/2026 // a / b 12:30", []],
    "a hash" => ["commit 7e2562d5e, (6de03a3)", [[:hash, "7e2562d5e"], [:hash, "6de03a3"]]],
    "a long hash" => ["#{"a" * 39}1", [[:hash, "#{"a" * 39}1"]]],
    "a range of hashes" => ["7e2562d..6de03a3", [[:hash, "7e2562d"], [:hash, "6de03a3"]]],
    "no hash" => ["defaced 12345678 7e2562 7E2562D x7e2562d 7e2562d5-6de0-11ee", []],
    "addresses of computers" => ["127.0.0.1:80 and 10.0.0.255.", [[:ip, "127.0.0.1:80"], [:ip, "10.0.0.255"]]],
    "no address of a computer" => ["1.2.3.256 1.2.3.4.5 1.2.3 0127.0.0.1", []]
  )
  test "finds" do |(text, expected)|
    assert_equal expected, found(text)
  end

  test "patterns of the user come before the usual ones" do
    assert_equal [[:pattern, "BUG-12"], [:path, "a/b.rb"]], found("BUG-12 a/b.rb", patterns: [/BUG-\d+/, /x*/])
    assert_equal [[:pattern, "b.rb"]], found("a/b.rb", patterns: [/b\.rb/])
    link = "\e]8;;https://e.com/BUG-1\aBUG-1\e]8;;\a"
    assert_equal [[:link, "https://e.com/BUG-1"]], found(link, patterns: [/BUG-\d/])
  end

  test "tells which pattern of the user has found something" do
    patterns = [/BUG-\d+/i, /x+/]
    hints = hints("xx a/b\r\nbug-1", patterns:).all
    assert_equal [patterns[0], patterns[1], nil], hints.map(&:pattern)
  end

  test "a pattern that takes too long finds nothing" do
    assert_equal [[:path, "a/b"]], found("#{"a" * 60}! a/b", patterns: [/((a|aa)+)\1?\2?$/])
  end

  test "long lines of dollars and braces take no long time" do
    ["$" * 5000, "${" * 2500, "${#{"a" * 5000}", "$a" * 2500, "${a}" * 1250].each do |text|
      terminal = build_terminal(cols: 80, rows: 70)
      terminal.feed(text)
      passage = Obentou::Input::Passage.at(terminal.screen, 0)
      limited = Regexp.new(Hints::PATH.source, Hints::PATH.options, timeout: 0.1)
      assert_nothing_raised { passage.each_match(limited) { nil } }
    end
  end

  test "finds what is wrapped, once, and what begins above the screen" do
    text = "https://example.com/a/long/one\r\nx\r\ny"
    hints = hints(text, cols: 10, rows: 5)
    assert_equal ["https://example.com/a/long/one"], hints.all.map(&:text)
    assert_equal [[0, 0, "a", :hint]], hints.labels
    hints = hints(text, cols: 10, rows: 4, history_limit: 10)
    assert_equal ["https://example.com/a/long/one"], hints.all.map(&:text)
    assert_equal [[0, 0, "a", :hint]], hints.labels
    assert_empty hints(text, cols: 10, rows: 2, history_limit: 10).labels
    assert_empty hints("x\r\ny\r\nhttps://e.com", rows: 2, history_limit: 10, scroll: 1).labels
  end

  test "labels begin at the bottom, and the same text has the same one" do
    labels = hints("a/one b/two\r\n弁 a/one\r\nc/three").labels
    assert_equal [[2, 0, "a", :hint], [1, 3, "s", :hint], [0, 0, "s", :hint], [0, 6, "d", :hint]], labels
  end

  test "no label is the beginning of another one" do
    { 1 => 1, 9 => 1, 10 => 2, 17 => 2, 18 => 2, 81 => 2, 82 => 3, 700 => 3 }.each do |count, longest|
      labels = Hints.names(count)
      assert_equal count, labels.uniq.size
      sorted = labels.sort
      assert_empty sorted.each_cons(2).select { |one, other| other.start_with?(one) }, count
      assert_equal labels.sort_by.with_index { |label, index| [label.length, index] }, labels
      assert_match(/\A[asdfghjkl]+\z/, labels.join)
      assert_operator labels.last.length, :<=, longest
    end
    assert_empty Hints.names(0)
  end

  test "typing a label chooses its text" do
    hints = hints("a/one b/two")
    assert_nil hints.press("x")
    assert_equal "b/two", hints.press("s").text
  end

  test "typing the beginning of a label leaves the ones that fit" do
    hints = hints((1..12).map { |number| "a/#{number.to_s * 3}x" }.join(" "))
    labels = hints.labels
    first = labels.map { |label| label[2] }.find { |label| label.length == 2 }
    assert_nil hints.press(first[0])
    rest = labels.select { |label| label[2].start_with?(first[0]) }
    rest = rest.map { |row, column, label, kind| [row, column, label[1..], kind] }
    assert_equal rest, hints.labels
    assert_nil hints.press("z")
    assert_equal rest, hints.labels
    hints.back
    assert_equal labels, hints.labels
    hints.press(first[0])
    assert_equal first, hints.press(first[1].upcase).label
  end

  test "labels stay on their text" do
    hints = hints("a/one\r\nb/two", rows: 2, history_limit: 10)
    @terminal.feed("\r\nc/three")
    assert_equal [[0, 0, "a", :hint]], hints.labels
  end

  test "says when there is nothing" do
    assert_true hints("nothing here").empty?
    assert_false hints("a/b").empty?
  end
end
