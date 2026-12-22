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

  test "is empty until it is extended" do
    selection = Obentou::Input::Selection.new(@screen, 2, 0)
    assert_true selection.empty?
    assert_equal "", selection.text
    selection.extend_to(3, 0)
    assert_false selection.empty?
  end
end
