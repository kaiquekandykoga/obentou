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
