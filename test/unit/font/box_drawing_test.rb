# frozen_string_literal: true

require "test_helper"

class BoxDrawingTest < Test::Unit::TestCase
  WIDTH = 8
  HEIGHT = 16

  def draw(char)
    Obentou::Font::BoxDrawing.new(WIDTH, HEIGHT).draw(char.ord).pixels.bytes.each_slice(WIDTH).to_a
  end

  def edges(char)
    rows = draw(char)
    { left: rows.map(&:first), right: rows.map(&:last), top: rows.first, bottom: rows.last }
      .transform_values { |edge| edge.chunk_while { |a, b| a == b }.count { |run| run[0].positive? } }
  end

  data(
    "─" => { left: 1, right: 1, top: 0, bottom: 0 }, "│" => { left: 0, right: 0, top: 1, bottom: 1 },
    "┌" => { left: 0, right: 1, top: 0, bottom: 1 }, "┼" => { left: 1, right: 1, top: 1, bottom: 1 },
    "═" => { left: 2, right: 2, top: 0, bottom: 0 }, "╔" => { left: 0, right: 2, top: 0, bottom: 2 },
    "╬" => { left: 2, right: 2, top: 2, bottom: 2 }, "╤" => { left: 2, right: 2, top: 0, bottom: 1 },
    "╭" => { left: 0, right: 1, top: 0, bottom: 1 }, "┛" => { left: 1, right: 0, top: 1, bottom: 0 }
  )
  test "lines reach exactly the edges they should" do |expected|
    assert_equal expected, edges(data_label)
  end

  test "a double line that meets a single one does not stick out" do
    assert_equal draw("│").last.index(255), draw("╒").flat_map { |row| [row.index(255)].compact }.min
    first_row = ->(char) { draw(char).index { |row| row.any?(&:positive?) } }
    assert_equal first_row.call("─"), first_row.call("╓")
  end

  test "neighbours connect" do
    assert_equal draw("─").map(&:last), draw("┐").map(&:first)
    assert_equal draw("─").map(&:last), draw("╮").map(&:first)
    assert_equal draw("│").last, draw("└").first
  end

  test "draws blocks" do
    assert_equal [255] * WIDTH * HEIGHT, draw("█").flatten
    assert_equal ([[0] * WIDTH] * 8) + ([[255] * WIDTH] * 8), draw("▄")
    assert_equal ([255] * 4) + ([0] * 4), draw("▌").first
    assert_equal [([255] * 4) + ([0] * 4), ([0] * 4) + ([255] * 4)], [draw("▚").first, draw("▚").last]
    assert_equal [0] * WIDTH, draw("▁").first
  end

  test "the lower half begins where the upper half ends, in line with the quadrants" do
    (15..20).each do |height|
      box = Obentou::Font::BoxDrawing.new(WIDTH, height)
      upper, lower, quadrants = %w[▀ ▄ ▖].map { |char| box.draw(char.ord).pixels.bytes }
      assert_equal upper.map { |value| 255 - value }, lower, "height #{height}"
      assert_equal quadrants.index(255), lower.index(255), "height #{height}"
    end
  end

  test "covers only what it can draw" do
    assert_true Obentou::Font::BoxDrawing.covers?("┼".ord)
    assert_true Obentou::Font::BoxDrawing.covers?(0xE0B0)
    assert_false Obentou::Font::BoxDrawing.covers?("a".ord)
  end

  test "draws everything it covers" do
    box = Obentou::Font::BoxDrawing.new(9, 19)
    covered = (0x2500..0x259F).to_a.push(0xE0B0, 0xE0B1, 0xE0B2, 0xE0B3).select { |code| box.class.covers?(code) }
    assert_operator covered.size, :>, 150
    covered.each do |code|
      pixels = box.draw(code).pixels
      assert_equal 9 * 19, pixels.bytesize
      assert_true pixels.bytes.any?(&:positive?), format("U+%04X is empty", code)
    end
  end
end
