# frozen_string_literal: true

require "test_helper"

class TerminalResizeTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)

  test "rewrapping keeps a space at the end of a row" do
    terminal = build_terminal(cols: 6)
    terminal.feed("hello world")
    terminal.resize(20, 4)
    assert_equal "hello world", screen_text(terminal)[0]
  end

  test "rewrapping keeps a space before a wide character that starts the next row" do
    terminal = build_terminal(cols: 6)
    terminal.feed("abcde 弁")
    terminal.resize(20, 4)
    assert_equal "abcde 弁", screen_text(terminal)[0]
    assert_equal [8, 0], cursor(terminal)
  end

  test "rewrapping removes the gap before a wide character that did not fit" do
    terminal = build_terminal(cols: 5)
    terminal.feed("弁弁弁")
    [6, 3, 5, 20].each { |cols| terminal.resize(cols, 4) }
    assert_equal "弁弁弁", screen_text(terminal)[0]
    assert_equal [6, 0], cursor(terminal)
  end

  test "rewrapping keeps text written into the gap" do
    terminal = build_terminal(cols: 5)
    terminal.feed("弁弁弁\e[1;5Hx")
    terminal.resize(20, 4)
    assert_equal "弁弁x弁", screen_text(terminal)[0]
  end

  test "rewrapping keeps a space written into the gap" do
    terminal = build_terminal(cols: 5)
    terminal.feed("弁弁弁\e[1;5H \e[2;3H")
    terminal.resize(20, 4)
    assert_equal "弁弁 弁", screen_text(terminal)[0]
  end

  test "rewrapping removes the gap from a row with a background" do
    terminal = build_terminal(cols: 5)
    terminal.feed("\e[41m\e[K弁弁弁")
    terminal.resize(20, 4)
    assert_equal "弁弁弁", screen_text(terminal)[0]
    assert_equal [6, 0], cursor(terminal)
  end

  test "rewrapping keeps text that was moved into the gap" do
    terminal = build_terminal(cols: 5)
    terminal.feed("弁a弁弁\e[1;1H")
    assert_equal %w[弁a弁 弁], screen_text(terminal).first(2)
    terminal.feed("\e[2J\e[H弁ab弁\e[1;1H\e[@")
    terminal.resize(20, 4)
    assert_equal " 弁ab弁", screen_text(terminal)[0]
  end

  data("wider" => [10, 4, %w[abcdef]],
       "only higher" => [5, 6, %w[abcde f]],
       "narrower" => [3, 4, %w[abc def]])
  test "a resize keeps the pending wrap" do |(cols, rows, expected)|
    terminal = build_terminal(cols: 5)
    terminal.feed("abcde")
    terminal.resize(cols, rows)
    terminal.feed("f")
    assert_equal expected, screen_text(terminal).reject(&:empty?)
  end

  test "a resize to the end of the text leaves a wrap pending" do
    terminal = build_terminal(cols: 6)
    terminal.feed("abcdef")
    terminal.resize(3, 4)
    terminal.feed("g")
    assert_equal ["abc", "def", "g", ""], screen_text(terminal)
  end

  # Rewrapping drops the blanks before the cursor, but not the character that
  # the next one would replace.
  data("once" => ["abc   ", [[3, 4]], %w[abc Z]],
       "several times" => [" xé ", [[12, 2], [6, 4], [3, 5]], [" xé", "Z"]],
       "a wide character" => ["a弁   ", [[3, 4]], %w[a弁 Z]],
       "a line of several rows" => ["abcdef  ", [[3, 4]], %w[abc def Z]],
       "a cursor that was moved" => ["abc\e[1;9H", [[3, 4]], %w[abc Z]],
       "a saved cursor" => ["abc   \e7\e[H", [[3, 4]], %w[abc Z], "\e8"],
       "an empty row" => ["abc\r\n\e[2;9H", [[3, 4]], ["abc", "  Z"]],
       "a blank last column" => ["ab\e[1;9H", [[3, 4]], ["abZ"]])
  test "a cursor after blanks does not replace the last character of a narrower row, with" do |data|
    input, sizes, expected, before = data
    terminal = build_terminal(cols: 20, rows: 3)
    terminal.feed(input)
    sizes.each { |size| terminal.resize(*size) }
    terminal.feed("#{before}Z")
    assert_equal expected, screen_text(terminal).reject(&:empty?)
  end

  data("without automatic wrapping" => "\e[?7labc   ", "on the alternate screen" => "\e[?1049habc   ")
  test "a cursor after blanks stays in the last column of a narrower row" do |input|
    terminal = build_terminal(cols: 20, rows: 3)
    terminal.feed(input)
    terminal.resize(3, 4)
    terminal.feed("Z")
    assert_equal ["abZ", "", "", ""], screen_text(terminal)
  end

  test "a resize without automatic wrapping leaves no wrap pending" do
    terminal = build_terminal(cols: 10)
    terminal.feed("\e[?7labcde")
    terminal.resize(5, 4)
    terminal.feed("f")
    assert_equal "abcdf", screen_text(terminal)[0]
  end

  data("wider" => [10, 4, ["abcdef", ""]],
       "only higher" => [5, 6, %w[abcde f]],
       "narrower" => [3, 4, ["abf", ""]])
  test "a resize of the alternate screen keeps the pending wrap" do |(cols, rows, expected)|
    terminal = build_terminal(cols: 5)
    terminal.feed("\e[?1049habcde")
    terminal.resize(cols, rows)
    terminal.feed("f")
    assert_equal expected, screen_text(terminal).first(2)
  end

  test "the saved cursor follows its text when the height changes" do
    feed("#{(1..10).to_a.join("\r\n")}\e[?1049h")
    @terminal.resize(10, 8)
    feed("\e[?1049l>")
    assert_equal %w[3 4 5 6 7 8 9 10>], screen_text(@terminal)
  end

  data("ESC 7" => ["\e7", "\e8"], "CSI s" => ["\e[s", "\e[u"], "mode 1049" => ["\e[?1049h", "\e[?1049l"])
  test "the saved cursor follows its text when the width changes" do |(save, restore)|
    feed("abcdefgh\r\nxy#{save}")
    @terminal.resize(3, 4)
    feed("#{restore}>")
    assert_equal ["abc", "def", "gh", "xy>"], screen_text(@terminal)
  end

  test "the saved cursor keeps its pending wrap" do
    terminal = build_terminal(cols: 5)
    terminal.feed("abcde\e[?1049h\e[?1049lf")
    assert_equal %w[abcde f], screen_text(terminal).first(2)
    terminal.feed("\e[3;1Habcde\e[?1049h")
    terminal.resize(10, 4)
    terminal.feed("\e[?1049lf")
    assert_equal "abcdef", screen_text(terminal)[1] # The first two rows are one line now.
  end

  test "a saved cursor below the text keeps its row" do
    feed("a\e[4;3H\e7\e[1;1H")
    @terminal.resize(5, 6)
    feed("\e8x")
    assert_equal ["a", "", "", "  x", "", ""], screen_text(@terminal)
  end

  test "a saved cursor that scrolled off stays on the screen" do
    feed("1\e7\r\n2\r\n3\r\n4")
    @terminal.resize(10, 2)
    feed("\e8x")
    assert_equal %w[3x 4], screen_text(@terminal)
  end

  test "the saved cursor of the alternate screen follows its row" do
    feed("\e[?1049h1\r\n2\r\n3\r\n4\e7")
    @terminal.resize(10, 2)
    feed("\e8x")
    assert_equal %w[3 4x], screen_text(@terminal)
  end

  test "a resize keeps the tab stops of the program" do
    terminal = build_terminal(cols: 20)
    terminal.feed("\e[3g\e[1;4H\eH\r")
    terminal.resize(30, 4)
    terminal.feed("\t")
    assert_equal 3, cursor(terminal)[0]
    terminal.feed("\t")
    assert_equal 24, cursor(terminal)[0]
  end

  test "tab stops survive a smaller window" do
    terminal = build_terminal(cols: 20)
    terminal.feed("\e[1;9H\e[g\e[1;14H\eH\r")
    [10, 20, 5, 30].each { |cols| terminal.resize(cols, 4) }
    stops = Array.new(5) { terminal.feed("\t").then { cursor(terminal)[0] } }
    assert_equal [13, 16, 24, 29, 29], stops
  end

  PIXEL = "\e_Ga=T,s=1,v=1,q=2;AAAAAA==\e\\"

  test "an image below the cursor moves with the end of the text" do
    terminal = build_terminal(cols: 10, rows: 6)
    terminal.feed("abcdefgh\r\n#{PIXEL}\e[H")
    rows = [[4, 6], [2, 6], [10, 6]].map do |size|
      terminal.resize(*size)
      terminal.screen.placements[0].row - terminal.screen.base
    end
    assert_equal [2, 4, 1], rows
  end

  # -- Images and the text around them -------------------------------------

  IMAGE = "\e_Ga=T,s=1,v=1,c=3,r=1,q=2;AAAAAA==\e\\"
  TALL_IMAGE = "\e_Ga=T,s=1,v=1,c=3,r=2,q=2;AAAAAA==\e\\"
  STAYING_IMAGE = "\e_Ga=T,s=1,v=1,c=3,r=1,C=1,q=2;AAAAAA==\e\\"

  # The row and the column of each image, after a resize to each width.
  def image_positions(terminal, *widths)
    widths.map do |cols|
      terminal.resize(cols, terminal.rows)
      screen = terminal.screen
      screen.placements.map { |placement| [placement.row - screen.base, placement.col] }
    end
  end

  data(
    "after a full row" => ["0123456789#{IMAGE}", [10, 20, 10, 5, 20], [[1, 0], [0, 10], [1, 0], [2, 0], [0, 10]]],
    "between texts" => ["0123456789#{IMAGE}ab", [20, 10, 5, 20], [[0, 10], [1, 0], [2, 0], [0, 10]]],
    "above another line" => ["0123456789#{IMAGE}\r\nnext", [20, 10, 20], [[0, 10], [1, 0], [0, 10]]],
    "below the cursor" => ["0123456789#{IMAGE}\e[H", [20, 10, 5, 20], [[0, 10], [1, 0], [2, 0], [0, 10]]],
    "away from the text" => ["0123456789x\b\e[K\e[2C#{STAYING_IMAGE}", [20, 10, 5, 20],
                             [[0, 12], [1, 2], [2, 2], [0, 12]]],
    "after wide characters" => ["弁弁弁弁弁#{IMAGE}", [20, 5, 10, 20], [[0, 10], [2, 2], [1, 0], [0, 10]]],
    "of several rows" => ["0123456789#{TALL_IMAGE}\r\nnext", [20, 10, 20], [[0, 10], [1, 0], [0, 10]]],
    "in a part of the row that stays" => ["01234567\e[1;3H#{STAYING_IMAGE}", [5, 10], [[0, 2], [0, 2]]],
    "in a part of the row that wraps" => ["01234567\e[1;7H#{STAYING_IMAGE}", [5, 10], [[1, 1], [0, 6]]],
    "past the end of a short row" => ["ab\e[1;7H#{STAYING_IMAGE}", [20, 5, 10], [[0, 6], [0, 6], [0, 6]]],
    "on an empty row below the text" => ["01234567\e[4;4H#{STAYING_IMAGE}\e[H", [5, 10], [[4, 3], [3, 3]]]
  )
  test "an image stays at its text" do |(input, widths, expected)|
    terminal = build_terminal(cols: 10, rows: 6)
    terminal.feed(input)
    assert_equal(expected.map { |position| [position] }, image_positions(terminal, *widths))
  end

  test "an image after the text of a wide screen gets a row of its own on a narrow one" do
    terminal = build_terminal(cols: 20, rows: 6)
    terminal.feed("0123456789#{IMAGE}\r\nnext")
    assert_equal [[[1, 0]], [[0, 10]]], image_positions(terminal, 10, 20)
    assert_equal ["0123456789", "next", ""], screen_text(terminal).first(3)
    terminal.resize(10, 6)
    assert_equal ["0123456789", "", "next"], screen_text(terminal).first(3)
    assert_equal [true, false, false], terminal.screen.lines.first(3).map(&:wrapped)
  end

  test "several images after a full row stay beside each other" do
    terminal = build_terminal(cols: 10, rows: 6)
    terminal.feed("0123456789#{IMAGE}#{IMAGE}")
    assert_equal [[[0, 10], [0, 13]], [[1, 0], [1, 3]], [[0, 10], [0, 13]], [[1, 0], [1, 3]]],
                 image_positions(terminal, 20, 10, 20, 10)
  end

  # An image does not count as text: the rows with it have none.
  test "an image adds nothing to the text of its row" do
    terminal = build_terminal(cols: 20, rows: 6)
    terminal.feed("0123456789#{IMAGE}")
    lengths = [10, 20, 5].map do |cols|
      terminal.resize(cols, 6)
      terminal.screen.lines.map(&:length)
    end
    assert_equal [[10, 0, 0, 0, 0, 0], [10, 0, 0, 0, 0, 0], [5, 5, 0, 0, 0, 0]], lengths
  end

  test "an image whose first row left the history stays above it" do
    terminal = build_terminal(cols: 10, rows: 2, history_limit: 1)
    terminal.feed("\e_Ga=T,s=1,v=1,c=3,r=4,q=2;AAAAAA==\e\\\r\nx")
    placement = terminal.screen.placements.first
    assert_operator placement.row, :<, terminal.screen.base - terminal.screen.history.size
    before = [placement.row, placement.col]
    [20, 5, 10].each { |cols| terminal.resize(cols, 2) }
    assert_equal [placement], terminal.screen.placements
    assert_equal before, [placement.row, placement.col]
  end

  test "the line of the cursor stays on a smaller screen" do
    terminal = build_terminal(cols: 10, rows: 10)
    terminal.feed("#{(1..10).map { |number| "l#{number}" }.join("\r\n")}\e[3;1H")
    terminal.resize(10, 5)
    assert_equal %w[l3 l4 l5 l6 l7], screen_text(terminal)
    assert_equal [0, 0], cursor(terminal)
    assert_equal 2, terminal.screen.history.size
  end

  test "a smaller screen forgets the images and the wrap below it" do
    terminal = build_terminal(cols: 5, rows: 6)
    terminal.feed("a\r\nb\r\nabcdefgh\r\nc\r\n#{PIXEL}\e[1;1H")
    terminal.resize(5, 3)
    assert_equal %w[a b abcde], screen_text(terminal)
    assert_empty terminal.screen.placements
    assert_false terminal.screen.lines.last.wrapped
  end

  def first_visible(terminal) = terminal.screen.visible_lines.first.text.rstrip

  def read_history(lines, scrolled:)
    build_terminal(cols: 10, rows: 3).tap do |terminal|
      lines.times { |index| terminal.feed("line#{index}-abcdefghijk\r\n") }
      terminal.screen.scroll_viewport(scrolled)
    end
  end

  test "a resize keeps the view of the history on its text" do
    terminal = read_history(6, scrolled: 100)
    assert_equal "line0-abcd", first_visible(terminal)
    terminal.resize(7, 3)
    assert_equal "line0-a", first_visible(terminal)
    terminal.resize(20, 3)
    assert_equal "line0-abcdefghijk", first_visible(terminal)
    terminal.resize(20, 2)
    assert_equal "line0-abcdefghijk", first_visible(terminal)
  end

  test "a view that starts inside a line shows the row with its start" do
    terminal = read_history(6, scrolled: 4)
    assert_equal "line3-abcd", first_visible(terminal)
    terminal.screen.scroll_viewport(-1)
    assert_equal "efghijk", first_visible(terminal)
    terminal.resize(8, 3)
    assert_equal "cdefghij", first_visible(terminal)
  end

  test "a resize leaves the view at the bottom" do
    terminal = read_history(6, scrolled: 0)
    [[7, 3], [20, 2], [5, 6]].each do |size|
      terminal.resize(*size)
      assert_equal 0, terminal.screen.scroll_offset
    end
  end

  data("in the last column" => ["abcdX\e[1;5H弁", "abcdX弁"],
       "as a part of a wide character" => ["abc弁\e[1;5H弁", "abc弁弁"])
  test "rewrapping keeps text that a wide character did not replace" do |(input, expected)|
    terminal = build_terminal(cols: 5)
    terminal.feed(input)
    terminal.resize(20, 4)
    assert_equal expected, screen_text(terminal)[0]
  end
end
