# frozen_string_literal: true

require "test_helper"

class ScreenTest < Test::Unit::TestCase
  def build(cols: 5, rows: 3, history: 100, text: nil)
    Obentou::Screen.new(cols:, rows:, history_limit: history).tap { |screen| type(screen, text) if text }
  end

  def type(screen, text)
    text.each_line do |line|
      screen.write(line.chomp.codepoints, Obentou::Style::DEFAULT)
      next unless line.end_with?("\n")

      screen.linefeed
      screen.carriage_return
    end
  end

  def visible(screen) = screen.lines.map { |line| line.text.rstrip }
  def history(screen) = screen.history.map { |line| line.text.rstrip }

  test "wraps long text only when another character arrives" do
    screen = build(text: "abcde")
    assert_equal [4, 0], [screen.x, screen.y]
    type(screen, "f")
    assert_equal %w[abcde f], visible(screen).first(2)
    assert_true screen.lines[0].wrapped
  end

  test "scrolls lines into the history" do
    screen = build(text: "1\n2\n3\n4\n5")
    assert_equal %w[3 4 5], visible(screen)
    assert_equal %w[1 2], history(screen)
  end

  test "limits the history" do
    screen = build(history: 2, text: "1\n2\n3\n4\n5\n6")
    assert_equal %w[2 3], history(screen)
  end

  test "keeps the viewport on the same text while output arrives" do
    screen = build(text: "1\n2\n3\n4\n5")
    screen.scroll_viewport(1)
    assert_equal(%w[2 3 4], screen.visible_lines.map { |line| line.text.rstrip })
    type(screen, "\n6")
    assert_equal(%w[2 3 4], screen.visible_lines.map { |line| line.text.rstrip })
    screen.scroll_viewport(-100)
    assert_equal 0, screen.scroll_offset
  end

  test "scrolls inside a region without touching the rest" do
    screen = build(rows: 4, text: "1\n2\n3\n4")
    screen.set_region(1, 2)
    screen.scroll_up(1, Obentou::Style::DEFAULT)
    assert_equal ["1", "3", "", "4"], visible(screen)
    screen.scroll_down(1, Obentou::Style::DEFAULT)
    assert_equal ["1", "", "3", "4"], visible(screen)
    assert_empty history(screen)
  end

  test "rewraps text when the width changes and restores it afterwards" do
    screen = build(text: "abcdefgh\nxy")
    screen.resize(3, 3)
    assert_equal %w[def gh xy], visible(screen)
    assert_equal ["abc"], history(screen)
    assert_equal [2, 2], [screen.x, screen.y]
    screen.resize(8, 3)
    assert_equal ["abcdefgh", "xy", ""], visible(screen)
    assert_equal [2, 1], [screen.x, screen.y]
  end

  test "does not split a wide character when it rewraps" do
    screen = build(cols: 6)
    3.times { screen.put("弁".ord, 2, Obentou::Style::DEFAULT) }
    screen.resize(5, 3)
    assert_equal ["弁弁", "弁", ""], visible(screen)
  end

  test "shrinking the height keeps the cursor line" do
    screen = build(rows: 4, text: "1\n2\n3")
    screen.resize(5, 2)
    assert_equal %w[2 3], visible(screen)
    assert_equal %w[1], history(screen)
    screen.resize(5, 3)
    assert_equal %w[1 2 3], visible(screen)
  end

  test "an anchored placement follows its line" do
    screen = build(text: "1\n2\n3")
    placement = Obentou::Graphics::Placement.new(image: nil, row: screen.base + 1, col: 0, cols: 2, rows: 1)
    screen.placements << placement
    type(screen, "\n4")
    assert_equal 0, placement.row - screen.base
    assert_equal [placement], screen.visible_placements
    type(screen, "\n5")
    assert_empty screen.visible_placements
  end

  test "drops placements that left the history" do
    screen = build(history: 1, text: "1\n2\n3")
    screen.placements << Obentou::Graphics::Placement.new(image: nil, row: screen.base, col: 0, cols: 1, rows: 1)
    type(screen, "\n4\n5")
    assert_empty screen.placements
  end

  test "a lower history limit forgets the oldest lines at once" do
    screen = build(rows: 2, text: "1\n2\n3\n4\n5\n6")
    screen.history_limit = 2
    assert_equal %w[3 4], history(screen)
    type(screen, "\n7")
    assert_equal %w[4 5], history(screen)
  end

  test "a history limit of zero forgets everything above the grid" do
    screen = build(rows: 2, text: "1\n2\n3\n4")
    screen.history_limit = 0
    type(screen, "\n5")
    assert_empty history(screen)
    assert_equal "4", screen.line_at(screen.base).text.rstrip
    assert_nil screen.line_at(screen.base - 1)
  end

  test "a lower history limit keeps the viewport and the placements inside the history" do
    screen = build(rows: 2, text: "1\n2\n3\n4\n5\n6")
    old, recent = [0, 3].map do |row|
      Obentou::Graphics::Placement.new(image: nil, row:, col: 0, cols: 1, rows: 1)
    end
    screen.placements.push(old, recent)
    screen.scroll_viewport(4)
    screen.history_limit = 2
    assert_equal 2, screen.scroll_offset
    assert_equal [recent], screen.placements
  end

  # -- Things that are no characters, such as images -----------------------

  test "completes a pending wrap as the next character would" do
    screen = build(text: "abcde")
    screen.complete_wrap
    assert_equal [0, 1, false], [screen.x, screen.y, screen.pending_wrap]
    assert_true screen.lines[0].wrapped
    type(screen, "f")
    assert_equal ["abcde", "f", ""], visible(screen)
  end

  test "completes a pending wrap at the bottom by scrolling" do
    screen = build(text: "1\n2\nabcde")
    screen.complete_wrap(Obentou::Style::DEFAULT.with(bg: 4, fg: 1))
    assert_equal ["2", "abcde", ""], visible(screen)
    assert_equal ["1"], history(screen)
    assert_equal [0, 2], [screen.x, screen.y]
    assert_equal [false, true, false], screen.lines.map(&:wrapped)
    assert_equal Obentou::Style::DEFAULT.with(bg: 4), screen.lines[2].styles[0]
  end

  test "completes a pending wrap at the bottom margin by scrolling the region" do
    screen = build(rows: 4, text: "1\n2\n3\n4")
    screen.set_region(1, 2)
    screen.move_to(0, 2)
    type(screen, "abcde")
    screen.complete_wrap
    assert_equal ["1", "abcde", "", "4"], visible(screen)
    assert_equal [0, 2], [screen.x, screen.y]
  end

  data("before the last column" => ["abcd", true], "on the last column without automatic wrapping" => ["abcde", false])
  test "completes no wrap" do |(text, autowrap)|
    screen = build
    screen.autowrap = autowrap
    type(screen, text)
    screen.complete_wrap
    assert_equal [4, 0], [screen.x, screen.y]
    assert_false screen.lines[0].wrapped
  end

  test "completes no wrap after the cursor moved to the last column" do
    screen = build
    screen.move_to(4, 1)
    screen.complete_wrap
    assert_equal [4, 1], [screen.x, screen.y]
  end

  data("inside the row" => [3, true, 3, false], "on the last column" => [4, true, 4, false],
       "past the last column" => [5, true, 4, true], "far past the last column" => [99, true, 4, true],
       "past the last column without automatic wrapping" => [5, false, 4, false],
       "inside the row without automatic wrapping" => [3, false, 3, false])
  test "moves after something that ends" do |(x, autowrap, column, pending)|
    screen = build
    screen.autowrap = autowrap
    screen.move_to(1, 1)
    screen.move_after(x)
    assert_equal [column, 1, pending], [screen.x, screen.y, screen.pending_wrap]
  end

  test "moving inside the row cancels a pending wrap" do
    screen = build(text: "abcde")
    screen.move_after(2)
    assert_equal [2, 0, false], [screen.x, screen.y, screen.pending_wrap]
  end

  test "text continues in the next row after something that ends past the last column" do
    screen = build
    screen.move_after(5)
    type(screen, "f")
    assert_equal ["", "f", ""], visible(screen)
    assert_true screen.lines[0].wrapped
  end
end
