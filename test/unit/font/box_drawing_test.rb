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

  # Cells are about as wide as high with half of the usual line height.
  test "rounded corners connect in cells of any shape" do
    sizes = (6..24).step(2).flat_map { |width| [width].product(((width * 2 / 3)..40).to_a) }
    sizes.each do |width, height|
      box = Obentou::Font::BoxDrawing.new(width, height)
      rows = ->(char) { box.draw(char.ord).pixels.bytes.each_slice(width).to_a }
      across = rows.call("─").map(&:first)
      down = rows.call("│").first
      { "╭" => [-1, -1], "╮" => [-1, 0], "╯" => [0, 0], "╰" => [0, -1] }.each do |char, (row, column)|
        corner = rows.call(char)
        assert_equal [down, across], [corner[row], corner.map { |line| line[column] }], "#{char} in #{width}x#{height}"
        line = corner.map(&:sum).drop_while(&:zero?).reverse.drop_while(&:zero?)
        assert_operator line.min, :>=, 128, "a gap in #{char} in #{width}x#{height}"
      end
    end
  end

  # The corners of a cell that a diagonal line reaches: upper left, upper right, lower left, lower right.
  DIAGONALS = { "╱" => [false, true, true, false], "╲" => [true, false, false, true], "╳" => [true] * 4 }.freeze

  test "diagonal lines go from corner to corner in cells of any shape" do
    [[4, 8], [8, 16], [9, 19], [16, 50], [17, 17], [36, 71]].each do |width, height|
      box = Obentou::Font::BoxDrawing.new(width, height)
      DIAGONALS.each do |char, expected|
        assert_true box.class.covers?(char.ord), "#{char} comes from the font"
        rows = box.draw(char.ord).pixels.bytes.each_slice(width).to_a
        corners = [rows.first.first, rows.first.last, rows.last.first, rows.last.last]
        assert_equal expected, corners.map(&:positive?), "#{char} in #{width}x#{height}"
        assert_true rows.all? { |row| row.any?(&:positive?) }, "a gap in #{char} in #{width}x#{height}"
      end
    end
  end

  test "the thinnest blocks are visible in cells of any size" do
    (2..8).to_a.product((3..16).to_a).each do |width, height|
      box = Obentou::Font::BoxDrawing.new(width, height)
      %w[▁ ▏ ▔ ▕].each do |char|
        assert_true box.draw(char.ord).pixels.bytes.any?(&:positive?), "#{char} in #{width}x#{height}"
      end
    end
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

  DASHED = { across: %w[┄ ┅ ┈ ┉ ╌ ╍], down: %w[┆ ┇ ┊ ┋ ╎ ╏] }.freeze

  # The dashes of a line and the gaps between them, as runs of pixels.
  def dashes(char, direction, length)
    size = direction == :across ? [length, 16] : [8, length]
    rows = Obentou::Font::BoxDrawing.new(*size).draw(char.ord).pixels.bytes.each_slice(size[0]).to_a
    rows = rows.transpose if direction == :down
    rows.max_by(&:sum).chunk_while { |a, b| a == b }.to_a
  end

  test "dashed lines are visible in cells of any size" do
    DASHED.each do |direction, chars|
      chars.product((1..12).to_a).each do |char, length|
        assert_true dashes(char, direction, length).any? { |run| run[0].positive? }, "#{char}, length #{length}"
      end
    end
  end

  test "dashed lines have all of their dashes when there is room" do
    { "┄" => 3, "┈" => 4, "╌" => 2 }.each do |char, count|
      ((count * 2)..40).each do |length|
        assert_equal count, dashes(char, :across, length).count { |run| run[0].positive? }, "#{char}, length #{length}"
      end
    end
  end

  test "dashes keep their size in normal cells" do
    line = ->(char, length) { dashes(char, :across, length).flatten.map { |value| value.zero? ? "." : "#" }.join }
    assert_equal ["##.##.###.", "#.#.#.#.", "###.###."], [line.call("┄", 10), line.call("┈", 8), line.call("╌", 8)]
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

  # Narrow fonts at the smallest size have cells that are one pixel wide.
  test "draws everything it covers in the smallest cells" do
    covered = (0x2500..0xE0FF).select { |code| Obentou::Font::BoxDrawing.covers?(code) }
    [[1, 1], [1, 2], [2, 1], [1, 5], [5, 1], [2, 2], [3, 7]].each do |width, height|
      box = Obentou::Font::BoxDrawing.new(width, height)
      covered.each do |code|
        name = "#{format("U+%04X", code)} in #{width}x#{height}"
        pixels = assert_nothing_raised(name) { box.draw(code).pixels }
        assert_equal width * height, pixels.bytesize, name
        assert_true pixels.bytes.any?(&:positive?), "#{name} is empty" if (0x256D..0x2570).cover?(code)
      end
    end
  end
end
