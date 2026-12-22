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
    selection.extend_to(3, 0)
    assert_false selection.empty?
  end
end

class LinkFinderTest < Test::Unit::TestCase
  include TerminalHelpers

  def link_at(text, x)
    terminal = build_terminal(cols: 60, rows: 2)
    terminal.feed(text)
    Obentou::Input::LinkFinder.find(terminal.screen, x, 0)
  end

  test "finds plain addresses and hyperlinks" do
    assert_equal "https://example.com/a?b=1", link_at("see https://example.com/a?b=1, ok", 10)
    assert_nil link_at("see https://example.com/a?b=1, ok", 1)
    assert_equal "http://a.b", link_at("\e]8;;http://a.b\alink\e]8;;\a", 1)
  end

  test "ignores hyperlinks that would do more than open a page" do
    assert_nil link_at("\e]8;;file:///bin/sh\alink\e]8;;\a", 1)
    assert_nil link_at("\e]8;;javascript:x\alink\e]8;;\a", 1)
  end
end
