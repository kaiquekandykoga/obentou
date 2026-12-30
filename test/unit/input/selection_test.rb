# frozen_string_literal: true

require "test_helper"

class SelectionTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @terminal = build_terminal(cols: 12, rows: 4)
    @terminal.feed("hello world\r\nsecond line!wrapped\r\n弁当 x")
    @screen = @terminal.screen
  end

  def select(from, to, mode: :cell)
    Obentou::Input::Selection.new(@screen, *from, mode:).tap { |selection| selection.extend_to(*to) }
  end

  test "selects cells in both directions" do
    assert_equal "ello", select([1, 0], [4, 0]).text
    assert_equal "ello", select([4, 0], [1, 0]).text
  end

  test "selects several lines and joins wrapped ones" do
    assert_equal "world\nsecond line!wrap", select([6, 0], [3, 2]).text
  end

  test "selects words and lines" do
    assert_equal "world", select([8, 0], [8, 0], mode: :word).text
    assert_equal "hello world", select([2, 0], [8, 0], mode: :word).text
    assert_equal "hello world", select([5, 0], [5, 0], mode: :line).text
  end

  test "selects the whole of a line that is wrapped" do
    @screen = screen("one\r\necho hello world\r\ntwo")
    [1, 2].each { |y| assert_equal "echo hello world", select([3, y], [3, y], mode: :line).text, "row #{y}" }
    selection = select([3, 2], [3, 2], mode: :line)
    assert_equal [[1, 0, 10], [2, 0, 10]], selection.visible_ranges
    assert_equal "echo hello world\ntwo", select([3, 2], [0, 3], mode: :line).text
    assert_equal "one\necho hello world", select([3, 2], [0, 0], mode: :line).text
  end

  test "selects the whole of a word that is wrapped" do
    @screen = screen("one\r\necho helloworld x\r\ntwo")
    [[6, 1], [9, 1], [0, 2], [4, 2]].each do |cell|
      assert_equal "helloworld", select(cell, cell, mode: :word).text, "at #{cell}"
    end
    assert_equal [[1, 5, 5], [2, 0, 5]], select([6, 1], [6, 1], mode: :word).visible_ranges
    assert_equal "one", select([0, 0], [0, 0], mode: :word).text
  end

  test "a word ends at the edge of the row when the text does not go on" do
    @screen = screen("echo hello\r\nworld")
    assert_equal "hello", select([6, 0], [6, 0], mode: :word).text
    assert_equal "world", select([0, 1], [0, 1], mode: :word).text
    @screen = screen("echo hello world")
    assert_equal "hello", select([6, 0], [6, 0], mode: :word).text
    @screen = screen("echo hell world")
    assert_equal "world", select([0, 1], [0, 1], mode: :word).text
  end

  test "a word goes on after the cell where a wide character did not fit" do
    @screen = screen("x abcdefg弁当 y")
    assert_true @screen.lines.first.gap?
    [[2, 0], [0, 1], [3, 1]].each do |cell|
      assert_equal "abcdefg弁当", select(cell, cell, mode: :word).text, "at #{cell}"
    end
  end

  test "a wide character that is not part of a word ends it" do
    @screen = screen("a、cd")
    assert_equal "cd", select([3, 0], [3, 0], mode: :word).text
    @screen = screen("abcdef弁、cd")
    assert_equal "cd", select([0, 1], [0, 1], mode: :word).text
  end

  test "selects a word that fills the whole history" do
    @terminal = build_terminal(cols: 10, rows: 3, history_limit: 3000)
    @terminal.feed("x" * 40_000)
    @screen = @terminal.screen
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    selection = select([5, 1], [5, 1], mode: :word)
    assert_equal 30_030, selection.text.length
    assert_equal [[0, 0, 10], [1, 0, 10], [2, 0, 10]], selection.visible_ranges
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
  end

  test "includes both halves of a wide character" do
    assert_equal "弁当", select([1, 3], [2, 3]).text
  end

  test "leaves out the cell where a wide character did not fit" do
    @screen = build_terminal(cols: 5, rows: 3).tap { |terminal| terminal.feed("abcd弁e") }.screen
    assert_equal "abcd弁e", select([0, 0], [4, 1]).text
    assert_equal "弁e", select([4, 0], [4, 1]).text
    assert_equal "abcd", select([0, 0], [4, 0]).text
    @screen = build_terminal(cols: 5, rows: 3).tap { |terminal| terminal.feed("abcd e") }.screen
    assert_equal "abcd e", select([0, 0], [4, 1]).text
  end

  test "lists the visible cells" do
    assert_equal [[0, 6, 6], [1, 0, 12], [2, 0, 4]], select([6, 0], [3, 2]).visible_ranges
  end

  test "stays on its text when the screen scrolls" do
    selection = select([0, 1], [5, 1])
    @terminal.feed("\r\n\r\n")
    assert_equal "second", selection.text
    assert_empty selection.visible_ranges
    @screen.scroll_viewport(1)
    assert_equal [[0, 0, 6]], selection.visible_ranges
  end

  data("the end" => [[0, 6], [1, 40], [[0, 6, 6], [1, 0, 12]], "world\nsecond line!"],
       "the beginning" => [[0, 40], [1, 6], [[1, 0, 6]], "\nsecond"],
       "both, in one row" => [[0, 20], [0, 40], [], ""], "nothing" => [[1, 3], [1, 3], [], ""])
  test "positions from outside can be past the last column" do |(from, to, ranges, text)|
    selection = Obentou::Input::Selection.between(@screen, from, to)
    assert_equal [ranges, text], [selection.visible_ranges, selection.text]
  end

  # The blanks at the end of a line are not wrapped.
  data("one row" => [4, [[1, 0, 4]]], "two rows" => [2, [[2, 0, 2], [3, 0, 2]]])
  test "the output of a command stays on a screen that became narrower" do |(cols, ranges)|
    terminal = build_terminal(cols: 20, rows: 4)
    terminal.feed("\e]133;A\a$ \e]133;B\ax\r\n\e]133;C\aabc   \e]133;D;0\a")
    terminal.resize(cols, 4)
    command = terminal.commands.last
    assert_operator command.finish[1], :>, cols
    selection = Obentou::Input::Selection.between(terminal.screen, command.output, command.finish)
    assert_equal [ranges, "abc"], [selection.visible_ranges, selection.text]
  end

  # A follower of the screen: the test tells which rows move, and how far.
  def move(selection, moves, rows = 0..3)
    selection.move { |row, column| (rows.cover?(row) ? moves : 0)&.then { |count| [row + count, column] } }
    selection
  end

  data("cells" => [:cell, "ello"], "a word" => [:word, "hello"], "a line" => [:line, "hello world"])
  test "goes with its text" do |(mode, text)|
    selection = select([1, 0], [4, 0], mode:)
    assert_equal text, selection.text
    @terminal.feed("\e[1;3r\e[H\eM")
    assert_equal text, move(selection, 1).text
    assert_equal [1], selection.visible_ranges.map(&:first)
  end

  test "goes with the whole of a word, or with none of it" do
    @screen = screen("one\r\necho helloworld x\r\ntwo")
    selection = select([6, 1], [6, 1], mode: :word)
    move(selection, 1, 2..3)
    assert_true selection.empty?
    selection = select([6, 1], [6, 1])
    move(selection, 1, 2..3)
    assert_equal "e", selection.text
  end

  data("one end is gone" => [nil, 0..0], "the ends move apart" => [1, 2..3], "all is gone" => [nil, 0..3])
  test "nothing is selected any more when" do |(moves, rows)|
    selection = move(select([0, 0], [3, 2]), moves, rows)
    assert_equal [true, "", [], false], [selection.empty?, selection.text, selection.visible_ranges,
                                         selection.on?(@screen)]
    assert_nothing_raised { move(selection, 1) }
  end

  data("the last row" => "\e[2;1H\e[L", "the first row" => "\e[2;1H\e[M")
  test "nothing is selected any more when a program pushes out" do |change|
    @screen = (terminal = build_terminal(cols: 8, rows: 6)).screen
    terminal.feed((1..10).map { |number| "r#{number}" }.join("\r\n"))
    selection = select([1, data_label == "the last row" ? 4 : 1], [3, 5])
    selection.follow
    terminal.feed(change)
    assert_equal [false, ""], [selection.on?(@screen), selection.text]
  end

  test "its beginning goes with the text before it is extended" do
    selection = Obentou::Input::Selection.new(@screen, 2, 0)
    move(selection, 1)
    selection.extend_to(3, 1)
    assert_equal [[1, 2, 2]], selection.visible_ranges
    assert_false move(Obentou::Input::Selection.new(@screen, 2, 0), nil).on?(@screen)
  end

  test "is empty until it is extended" do
    selection = Obentou::Input::Selection.new(@screen, 2, 0)
    assert_true selection.empty?
    assert_equal "", selection.text
    selection.extend_to(3, 0)
    assert_false selection.empty?
  end

  private

  def screen(text) = build_terminal(cols: 10, rows: 4).tap { |terminal| terminal.feed(text) }.screen
end

# A block of cells, and what stays in a pane.
class SelectionInPaneTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @terminal = build_terminal(cols: 17, rows: 6)
    @terminal.feed("\e[?1049h")
    show("one two │see http", "three   │://a.b/c", "/x/long/│", "path b  │  z", "弁当弁当│end", "status")
  end

  def show(*rows) = @terminal.feed(rows.map.with_index(1) { |row, y| "\e[#{y};1H\e[K#{row}" }.join)

  def select(from, to = from, mode: :cell, alone: false)
    pane = Obentou::Input::Panes.of(@terminal).at(*from) unless mode == :block || alone
    Obentou::Input::Selection.new(@terminal.screen, *from, mode:, pane:).tap { |selection| selection.extend_to(*to) }
  end

  test "stays in the columns of its pane" do
    selection = select([4, 0], [2, 1])
    assert_equal ["two\nthr", [[0, 4, 4], [1, 0, 3]]], [selection.text, selection.visible_ranges]
    selection = select([13, 0], [10, 3])
    assert_equal "http://a.b/c\n\n", selection.text
    assert_equal [[0, 13, 4], [1, 9, 8], [2, 9, 8], [3, 9, 2]], selection.visible_ranges
  end

  test "stays in its pane when the mouse leaves it" do
    assert_equal "two\nthree", select([4, 0], [16, 1]).text
    assert_equal [[0, 9, 5]], select([13, 0], [2, 0]).visible_ranges
    assert_equal("end", select([9, 4], [3, 5]).then { |selection| selection.extend_to(16, 5) && selection.text })
    assert_equal 4, select([9, 3], [3, 5]).visible_ranges.last[0]
  end

  test "a line is the rows that it fills in the pane" do
    assert_equal "one two", select([1, 0], mode: :line).text
    selection = select([10, 1], mode: :line)
    assert_equal ["see http://a.b/c", [[0, 9, 8], [1, 9, 8]]], [selection.text, selection.visible_ranges]
    assert_equal "弁当弁当", select([1, 4], mode: :line).text
  end

  test "a word ends at the border, or goes on in the next row of the pane" do
    assert_equal "/x/long/path", select([3, 2], mode: :word).text
    assert_equal "http://a.b/c", select([10, 1], mode: :word).text
    assert_equal "end", select([10, 4], mode: :word).text
    assert_equal [[4, 9, 3]], select([10, 4], mode: :word).visible_ranges
  end

  test "follows its text and stays in its columns" do
    selection = select([9, 0], [10, 1])
    selection.move { |row, column| [row + 1, column] }
    assert_equal [[1, 9, 8], [2, 9, 2]], selection.visible_ranges
    assert_true selection.on?(@terminal.screen)
  end

  test "without panes, only wrapped rows join, and horizontal lines are text" do
    full = "x" * 17
    show("one two", full, "yy z", "─" * 17, "end", "")
    assert_equal "two\n#{full}\nyy z\n#{"─" * 17}\nend", select([4, 0], [16, 4]).text
    assert_equal full, select([3, 1], mode: :word).text
    assert_equal full, select([3, 1], mode: :line).text
    show("", full, "", "", "", "")
    @terminal.feed("\e[2;1H#{full}yy z")
    assert_equal "#{full}yy z", select([3, 1], mode: :line).text
  end

  test "a block is a rectangle of any cells, in all directions" do
    [[[4, 0], [10, 1]], [[10, 1], [4, 0]], [[10, 0], [4, 1]], [[4, 1], [10, 0]]].each do |from, to|
      selection = select(from, to, mode: :block)
      assert_equal "two │se\ne   │:/", selection.text
      assert_equal [[0, 4, 7], [1, 4, 7]], selection.visible_ranges
    end
    assert_equal "one\nthr\n/x/\npat", select([0, 0], [2, 3], mode: :block).text
  end

  test "a block leaves out the blanks at the end of its rows, and has both halves of wide characters" do
    assert_equal "two\ne\nong/\n b\n弁当", select([4, 0], [7, 4], mode: :block).text
    selection = select([1, 3], [2, 4], mode: :block)
    assert_equal ["at\n弁当", [[3, 1, 2], [4, 0, 4]]], [selection.text, selection.visible_ranges]
  end

  test "a block is empty until it is extended, and goes with its text" do
    selection = Obentou::Input::Selection.new(@terminal.screen, 2, 0, mode: :block)
    assert_true selection.empty?
    selection.extend_to(0, 1)
    selection.move { |row, column| [row + 1, column] }
    assert_equal [[1, 0, 3], [2, 0, 3]], selection.visible_ranges
    selection.move { |row, column| [row, column] if row == 1 }
    assert_true selection.empty?
  end

  test "a block does not join the rows of a wrapped line" do
    terminal = build_terminal(cols: 5, rows: 3)
    terminal.feed("abcdefgh")
    selection = Obentou::Input::Selection.new(terminal.screen, 1, 0, mode: :block)
    selection.extend_to(4, 1)
    assert_equal "bcde\ngh", selection.text
  end

  test "a window that became smaller cuts it off" do
    selection = select([9, 0], [16, 1])
    @terminal.resize(12, 6)
    assert_equal [[0, 9, 3], [1, 9, 3]], selection.visible_ranges
    @terminal.resize(5, 6)
    assert_equal [], selection.visible_ranges
    assert_nothing_raised { selection.extend_to(3, 3) && selection.text }
  end
end
