# frozen_string_literal: true

require "test_helper"

class PassageTest < Test::Unit::TestCase
  include TerminalHelpers

  Passage = Obentou::Input::Passage

  def screen(text, cols: 10, rows: 4, **)
    build_terminal(cols:, rows:, **).tap { |terminal| terminal.feed(text) }.screen
  end

  def cells(passage, text)
    from = passage.text.byteindex(text)
    passage.cells(from, from + text.bytesize)
  end

  test "joins the rows of a wrapped line from any of them" do
    screen = screen("one\r\nhello bento world\r\ntwo")
    [1, 2].each do |row|
      passage = Passage.at(screen, row)
      assert_equal ["hello bento world", 1, 2], [passage.text, passage.first, passage.last]
    end
    assert_equal(["one", 0, 0], Passage.at(screen, 0).then { |passage| [passage.text, passage.first, passage.last] })
    assert_nil Passage.at(screen, 4)
    assert_nil Passage.at(screen, -1)
  end

  test "maps text to cells over several rows" do
    passage = Passage.at(screen("hello bento world"), 0)
    assert_equal [[0, 6, 4], [1, 0, 1]], cells(passage, "bento")
    assert_equal [[1, 2, 5]], cells(passage, "world")
    assert_equal [1, 2], passage.position(passage.text.byteindex("world"))
  end

  test "tells which part of the text some rows have" do
    passage = Passage.at(screen("one\r\nhello bento world"), 1)
    assert_equal "hello bent", passage.text[passage.offsets(1, 1)]
    assert_equal "o world", passage.text[passage.offsets(2, 9)]
  end

  test "maps wide characters and clusters to their cells" do
    passage = Passage.at(screen("a弁e\u0301当x"), 0)
    assert_equal "a弁e\u0301当x", passage.text
    assert_equal [[0, 1, 2]], cells(passage, "弁")
    assert_equal [[0, 3, 1]], cells(passage, "e")
    assert_equal [[0, 3, 1]], cells(passage, "\u0301")
    assert_equal [[0, 3, 3]], cells(passage, "e\u0301当")
    assert_equal [[0, 6, 1]], cells(passage, "x")
  end

  test "leaves out the cell where a wide character did not fit" do
    passage = Passage.at(screen("abcdefghi弁x"), 0)
    assert_equal "abcdefghi弁x", passage.text
    assert_equal [[0, 8, 1], [1, 0, 2]], cells(passage, "i弁")
  end

  test "a line without an end is cut into parts that overlap" do
    screen = screen("x" * 3000, history_limit: 1000)
    parts = []
    row = 0
    while (passage = Passage.at(screen, row))
      parts << passage
      row = passage.last + 1
    end
    assert_equal 0, parts.first.first
    assert_equal 299, parts.last.last
    assert_operator parts.map { |part| part.text.length }.max, :<=, (Passage::ROWS + Passage::OVERLAP) * 10
    assert_operator parts.first.text.length, :>, parts.first.size
    assert_equal 3000, parts.sum(&:size)
    parts.each { |part| assert_equal part.first, Passage.at(screen, part.last).first }
  end
end
