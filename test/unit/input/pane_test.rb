# frozen_string_literal: true

require "test_helper"

class PaneTest < Test::Unit::TestCase
  include TerminalHelpers

  Pane = Obentou::Input::Pane
  Panes = Obentou::Input::Panes

  def panes(*rows, cols: 11, before: "\e[?1049h")
    @terminal = build_terminal(cols:, rows: rows.size)
    @terminal.feed(before + rows.map.with_index(1) { |row, y| "\e[#{y};1H#{row}" }.join)
    Panes.of(@terminal)
  end

  # As [left, top, columns, rows], or nil.
  def at(panes, x, y) = panes.at(x, y)&.then { |pane| [pane.left, pane.top, pane.cols, pane.rows] }

  test "finds the panes beside each other, above a status line" do
    found = panes("ab   │cd   ", "ab   │cd   ", "ab   │cd   ", "ab   │cd   ", "[0] 0:zsh* ")
    assert_equal [0, 0, 5, 4], at(found, 0, 0)
    assert_equal [0, 0, 5, 4], at(found, 4, 3)
    assert_equal [6, 0, 5, 4], at(found, 6, 2)
    assert_nil at(found, 8, 4), "in the status line"
    assert_nil at(found, 5, 2), "on the border"
  end

  test "the status line can be the first row" do
    found = panes("[0] 0:zsh* ", "ab   │cd   ", "ab   │cd   ", "ab   │cd   ")
    assert_equal [6, 1, 5, 3], at(found, 9, 1)
  end

  test "a horizontal border ends a pane" do
    found = panes("ab   │cd   ", "ab   │cd   ", "ab   ├─────", "ab   │ef   ", "ab   │ef   ", "ab   │ef   ")
    assert_equal [0, 0, 5, 6], at(found, 0, 2)
    assert_equal [6, 0, 5, 2], at(found, 8, 1)
    assert_equal [6, 3, 5, 3], at(found, 8, 3)
    found = panes("abc        ", "abc        ", "─────┬─────", "ab   │ef   ", "ab   │ef   ", "ab   │ef   ")
    assert_nil at(found, 8, 1)
    assert_equal [6, 3, 5, 3], at(found, 8, 3)
  end

  # Editors, pagers and other programs draw them, and their text is one.
  data("a line" => "───────────", "a title" => "─ 2 ───────", "a title at the end" => "─────── [x]")
  test "without a vertical border, a horizontal one makes no pane" do |line|
    found = panes("abc", "abc", line, "def", "def", "def")
    assert_equal([nil] * 6, (0..5).map { |y| at(found, 1, y) })
  end

  data("heavy" => "┃┣━", "double" => "║╠═", "light" => "│├─")
  test "knows the kinds of lines" do |kind|
    vertical, junction, horizontal = kind.chars
    row = "ab   #{vertical}cd   "
    found = panes(row, row, row, "ab   #{junction}#{horizontal * 5}", row, row)
    assert_equal [6, 0, 5, 3], at(found, 8, 1)
  end

  test "knows borders in the line drawing set of old terminals" do
    line = ->(char) { "\e(0#{char}\e(B" }
    found = panes(*["ab   #{line["x"]}cd   "] * 3, "ab   #{line["tqqqqq"]}", *["ab   #{line["x"]}cd   "] * 2)
    assert_equal [6, 0, 5, 3], at(found, 8, 1)
  end

  # Those of the option "pane-border-indicators" of tmux.
  test "arrows can be a part of a border" do
    found = panes("ab   │cd   ", "ab   →cd   ", "ab   │cd   ", "ab   ├↑────", "ab   ←ef   ", "ab   │ef   ")
    assert_equal [0, 0, 5, 6], at(found, 0, 1)
    assert_equal [6, 0, 5, 3], at(found, 8, 1)
    assert_equal [6, 4, 5, 2], at(found, 8, 4)
    assert_nil at(panes("ab   →cd   ", "ab   →cd   ", "ab   →cd   ", "ab   →cd   "), 0, 0)
  end

  test "a horizontal border can have a title" do
    found = panes("─ 0 ─┬─ 1 ─", "ab   │cd   ", "ab   │cd   ", "ab   ├─ 2 ─", "ab   │cd   ")
    assert_equal [0, 1, 5, 4], at(found, 0, 1)
    assert_equal [6, 1, 5, 2], at(found, 8, 2)
    assert_equal [6, 4, 5, 1], at(found, 8, 4)
  end

  # tmux 3.8 puts buttons there, and shortens the title for them.
  test "a title can reach the end of a horizontal border" do
    found = panes("─ 0 x┬─ 1 [x]", "ab   │cd    ", "ab   │cd    ", "─ 2 x┼─ 3 [x]", "ab   │cd    ", cols: 13)
    assert_equal [[0, 1, 5, 2], [6, 1, 7, 2]], [at(found, 0, 1), at(found, 8, 2)]
    assert_equal [[0, 4, 5, 1], [6, 4, 7, 1]], [at(found, 0, 4), at(found, 8, 4)]
  end

  test "a line that a program draws in its pane is no border" do
    found = panes("ab   │cd   ", "ab   │─────", "─────│cd   ", "ab   │cd   ")
    assert_equal [[0, 0, 5, 4], [6, 0, 5, 4]], [at(found, 0, 0), at(found, 6, 3)]
  end

  data(
    "a lone character" => ["a", "b", "ab   │cd", "a", "b", "c"],
    "a short line" => ["a", "ab   │cd", "ab   │cd", "a", "b", "c"],
    "a line that ends nowhere" => ["a", "b", "a    │b", "a    │b", "a    │b", "b", "c", "c"],
    "a table" => ["┌───┬───┐", "│ a │ b │", "├───┼───┤", "│ 1 │ 2 │", "│ 3 │ 4 │", "│ 5 │ 6 │", "└───┴───┘", "$"],
    "a table without a frame" => [" a │ b", "───┼───", " 1 │ 2", " 3 │ 4", " 5 │ 6", ":"],
    "a tree" => ["├── a", "│   ├── b", "│   ├── c", "│   └── d", "├── e", "└── f", "$"],
    "ASCII" => ["a    |b", "a    |b", "a    |b", "a    |b"]
  )
  test "takes for no pane" do |rows|
    found = panes(*rows)
    rows.size.times { |y| [0, 4, 7].each { |x| assert_nil at(found, x, y), "#{x} #{y}" } }
  end

  test "a screen of less than three rows can have panes" do
    assert_equal [6, 0, 5, 2], at(panes("ab   │cd   ", "ab   │cd   "), 7, 0)
  end

  test "looks for none on the primary screen" do
    assert_nil panes(*["ab   │cd   "] * 4, before: "")
  end

  test "every cell but those of vertical borders is in one of all panes" do
    found = panes("ab   │cd   ", "ab   ├─────", "ab   │ef   ", "ab   │ef   ", "status")
    cells = found.all.flat_map do |pane|
      pane.rows.times.flat_map { |y| pane.cols.times.map { |x| [pane.left + x, pane.top + y] } }
    end
    assert_equal cells.uniq, cells
    assert_equal (11 * 5) - 4, cells.size
  end

  test "the area of a cell is its pane, or the rows without one, or the whole screen" do
    found = panes("ab   │cd   ", "ab   │cd   ", "ab   │cd   ", "status")
    areas = [[8, 1], [8, 3], [5, 1]].map { |x, y| found.area(x, y) }
    assert_equal([[6, 0, 5, 3], [0, 3, 11, 1], [0, 0, 11, 4]], areas.map { |a| [a.left, a.top, a.cols, a.rows] })
  end

  test "reads like a screen, with rows that go on" do
    pane = panes("ab   │abcde", "ab   │fg   ", "ab   │弁当x", "ab   │    y").at(6, 0)
    assert_equal(["abcde", "fg   ", "弁当x", "    y"], (0..3).map { |row| pane.line_at(row).text })
    assert_equal([true, false, false, false], (0..3).map { |row| pane.line_at(row).wrapped })
    assert_nil pane.line_at(-1)
    assert_nil pane.line_at(4)
    assert_equal(["ab   │abcde", false], @terminal.screen.line_at(0).then { |line| [line.text, line.wrapped] })
  end

  test "a row does not go on at a frame, nor before one" do
    pane = panes("abcdefghij│", "abcdefghijk", "└──────────", cols: 11).area(0, 0)
    assert_equal([false, false], (0..1).map { |row| pane.line_at(row).wrapped })
  end

  test "stays in its place while the text scrolls" do
    pane = panes("ab   │cd   ", "ab   │cd   ", "ab   │cd   ").at(7, 1)
    @terminal.feed("\e[3;1H\nxy   │zz   ")
    top = @terminal.screen.viewport_top
    assert_equal ["zz   ", top], [pane.line_at(top + 2).text, pane.viewport_top]
  end

  test "a hostile screen takes no long time" do
    rows = ["┼" * 300] * 100
    found = panes(*rows, cols: 300)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    found.at(5, 5)
    found.all
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1
  end
end
