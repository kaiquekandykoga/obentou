# frozen_string_literal: true

require "test_helper"

# Programs such as tmux draw every row on its own.
class HintsPanesTest < Test::Unit::TestCase
  include TerminalHelpers

  def hints(*rows, cols: 25, before: "\e[?1049h")
    @terminal = build_terminal(cols:, rows: rows.size)
    @terminal.feed(before + rows.map.with_index(1) { |row, y| "\e[#{y};1H#{row}" }.join)
    Obentou::Input::Hints.new(@terminal.screen, panes: Obentou::Input::Panes.of(@terminal))
  end

  def found(...)
    hints(...).all.map { |hint| [hint.kind, hint.text, hint.row, hint.column] }.sort_by { |hint| hint[2..] }
  end

  test "links, paths and hashes go on in the next row of their pane" do
    rows = ["see /usr/lib│http://a.b/c", "/x.rb:12 ok │d e         ", "id 7e2562d5e│lib/obentou/",
            "aa          │app.rb x    ", "[0] 0:zsh* /tmp/a"]
    assert_equal [[:path, "/usr/lib/x.rb:12", 0, 4], [:link, "http://a.b/cd", 0, 13], [:hash, "7e2562d5eaa", 2, 3],
                  [:path, "lib/obentou/app.rb", 2, 13], [:path, "/tmp/a", 4, 11]], found(*rows)
  end

  test "text of the pane beside it never gets into one" do
    rows = ["x /usr/lib│/a/b ", "http://a.b│/c   ", "          │/d   "]
    right = found(*rows, cols: 16).select { |hint| hint[3] == 11 }
    assert_equal([["/a/b", 0], ["/c", 1], ["/d", 2]], right.map { |hint| hint[1, 2] })
    rows = ["x /usr/lib│/a/b ", "   ok     │     ", "http://a.b│/c   "]
    assert_equal(%w[/usr/lib /a/b http://a.b /c], found(*rows, cols: 16).map { |hint| hint[1] })
  end

  test "the same thing in two panes has one label at both places" do
    hints = hints(*["/tmp/a   │ /tmp/a"] * 3, cols: 18)
    assert_equal [[0, 0], [0, 11], [1, 0], [1, 11], [2, 0], [2, 11]], hints.labels.map { |row, x, *| [row, x] }.sort
    assert_equal 1, hints.labels.map { |label| label[2] }.uniq.size
  end

  test "patterns of the user go on too, and begin at the right cell after wide characters" do
    screen = hints("ab │弁当 JIR", "   │A-12 x  ", "   │        ", cols: 12)
    assert_empty screen.all
    hint = Obentou::Input::Hints.new(@terminal.screen, patterns: [/JIRA-\d+/],
                                                       panes: Obentou::Input::Panes.of(@terminal)).all.first
    assert_equal ["JIRA-12", 0, 9], [hint.text, hint.row, hint.column]
  end

  test "rows go on over the whole screen only while it is the alternate one" do
    rows = ["see /usr/li", "b/x.rb ok"]
    assert_equal [[:path, "/usr/lib/x.rb", 0, 4]], found(*rows, cols: 11)
    assert_equal(["/usr/li", "b/x.rb"], found(*rows, cols: 11, before: "").map { |hint| hint[1] })
  end

  test "the hints of a dialog know the panes" do
    hints("/usr/lib│a", "/x.rb   │b", "        │c", cols: 10)
    dialog = Obentou::Input::HintDialog.new(@terminal, []) { |hint| assert_equal "/usr/lib/x.rb", hint.text }
    assert_equal 1, dialog.labels.size
    dialog.key(Obentou::Input::KeyPress.parse(dialog.labels.first[2]))
    assert_false dialog.open?
  end

  test "a large screen full of text takes no long time" do
    half = "/usr/lib/ruby/x7e2562d5e(a[b{c." * 5
    rows = ["#{half[0, 119]}│#{half[0, 120]}"] * 70
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    hints(*rows, cols: 240)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
  end
end
