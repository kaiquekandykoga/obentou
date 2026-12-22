# frozen_string_literal: true

require "test_helper"

class PlacementTest < Test::Unit::TestCase
  IMAGE = Obentou::Graphics::Image.new(width: 80, height: 60, channels: 3, pixels: "")

  # Covers 8x3 cells of 10x20 pixels, unless the test says more.
  def build(**)
    Obentou::Graphics::Placement.new(image: IMAGE, row: 100, col: 5, cols: 8, rows: 3, width: 8.0, height: 3.0,
                                     erasable: true, **)
  end

  def area(piece) = [piece.row, piece.col, piece.rows, piece.cols]

  # The pixel of the image that the placements show at a point of the grid.
  def pixels_at(placements, row, col)
    placements.filter_map do |placement|
      x = col - placement.col
      y = row - placement.row
      next unless x.between?(0, placement.width) && y.between?(0, placement.height)

      left, top, width, height = placement.source || [0, 0, IMAGE.width, IMAGE.height]
      [left + (x * width.fdiv(placement.width)), top + (y * height.fdiv(placement.height))]
    end
  end

  # Compares the middles of the quarters of all cells in and around the image.
  def assert_only_erased(placement, pieces, row, columns)
    (98..104).each do |line|
      (3..14).to_a.product([0.25, 0.75], [0.25, 0.75]) do |column, x, y|
        erased = line == row && columns.cover?(column)
        expected = erased ? [] : pixels_at([placement], line + y, column + x)
        actual = pixels_at(pieces, line + y, column + x)
        assert_equal expected.size, actual.size, "line #{line}, column #{column}"
        expected.flatten.zip(actual.flatten) { |one, other| assert_in_delta one, other, 1e-6 }
      end
    end
  end

  test "is not erasable unless it is asked for" do
    assert_false Obentou::Graphics::Placement.new(image: IMAGE).erasable
    assert_true build.erasable
  end

  test "leaves the parts around the erased cells" do
    pieces = build(z: 2, id: 0).without(101, 7, 3)
    assert_equal([[100, 5, 1, 8], [101, 5, 1, 2], [101, 10, 1, 3], [102, 5, 1, 8]], pieces.map { |piece| area(piece) })
    assert_equal [[0, 0, 80, 20], [0, 20, 20, 20], [50, 20, 30, 20], [0, 40, 80, 20]], pieces.map(&:source)
    assert_equal([[8, 1], [2, 1], [3, 1], [8, 1]], pieces.map { |piece| [piece.width, piece.height] })
    assert_equal [[IMAGE, 2, 0, true]], pieces.map { |piece| [piece.image, piece.z, piece.id, piece.erasable] }.uniq
  end

  data("above" => [99, 5, 8], "below" => [103, 5, 8], "left" => [101, 0, 5], "right" => [101, 13, 5],
       "nothing" => [101, 7, 0])
  test "stays the same when no cell is erased" do |(row, first, count)|
    placement = build
    pieces = placement.without(row, first, count)
    assert_equal 1, pieces.size
    assert_same placement, pieces.first
  end

  data("first row" => [100, 5, 8, 1], "last row" => [102, 0, 99, 1], "middle row" => [101, 5, 8, 2],
       "first cell" => [100, 5, 1, 2], "last cell" => [102, 12, 1, 2], "over the left side" => [101, 0, 6, 3],
       "over the right side" => [101, 12, 9, 3])
  test "makes only the parts that are left" do |(row, first, count, size)|
    placement = build
    pieces = placement.without(row, first, count)
    assert_equal size, pieces.size
    assert_only_erased(placement, pieces, row, first...(first + count))
  end

  test "disappears with its only cells" do
    assert_empty build(rows: 1, height: 0.5).without(100, 5, 8)
  end

  test "keeps every pixel in its place for any size and part of the image" do
    [{}, { width: 7.3, height: 2.6 }, { source: [11, 7, 31, 23], width: 7.9, height: 2.1 }].each do |options|
      placement = build(**options)
      (99..103).to_a.product((3..13).to_a, [1, 2, 9]) do |row, first, count|
        assert_only_erased(placement, placement.without(row, first, count), row, first...(first + count))
      end
    end
  end

  test "can be cut again and again" do
    placement = build(width: 7.3, height: 2.6)
    pieces = [placement]
    [[101, 7, 1], [100, 6, 2], [101, 9, 2], [102, 5, 1]].each do |cells|
      pieces = pieces.flat_map { |piece| piece.without(*cells) }
    end
    points = [[100.5, 5.5], [100.5, 12.2], [101.5, 6.5], [101.5, 8.5], [101.5, 11.5], [102.3, 6.5]]
    points.each do |row, col|
      pixels_at(pieces, row, col).flatten.zip(pixels_at([placement], row, col).flatten) do |actual, expected|
        assert_in_delta expected, actual, 1e-6
      end
      assert_equal 1, pixels_at(pieces, row, col).size
    end
    [[100.5, 6.5], [101.5, 7.5], [101.5, 9.5], [102.3, 5.5]].each { |point| assert_empty pixels_at(pieces, *point) }
  end

  # The last cell can exist only because of rounding.
  data("exactly" => 7.0, "rounded" => 7.000000000000002)
  test "drops parts that show nothing" do |width|
    pieces = build(rows: 1, height: 1.0, width:).without(100, 5, 7)
    assert_empty pieces
  end
end

class ErasablePlacementTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @terminal = build_terminal(cols: 20, rows: 10)
    @terminal.set_cell_size(10, 20)
  end

  def placements = @terminal.screen.placements

  def image(width, height)
    Obentou::Graphics::Image.new(width:, height:, channels: 3, pixels: "")
  end

  def place(row, col, width, height, **)
    @terminal.feed("\e[#{row + 1};#{col + 1}H")
    @terminal.place_image(image(width * 10, height * 20), move: :stay, **)
  end

  test "sixel and iTerm2 images are erasable, others are not" do
    png = [Obentou::Graphics::Png.encode(1, 1, "\0" * 4)].pack("m0")
    @terminal.feed("\ePq~\e\\\e[5;5H\e]1337;File=inline=1:#{png}\a")
    @terminal.feed("\e[9;9H\e_Ga=T,f=100;#{png}\e\\")
    place(0, 15, 1, 1)
    assert_equal [true, true, false, false], placements.map(&:erasable)
  end

  test "an erasable image replaces the erasable ones inside its cells" do
    place(2, 2, 3, 1, erasable: true, z: 1)
    place(3, 4, 1, 1, erasable: true)
    outside = place(3, 4, 5, 1, erasable: true)
    kept = place(2, 2, 1, 1)
    new = place(2, 2, 4, 2, erasable: true)
    assert_equal [outside, kept, new], placements
  end

  test "an image that is not erasable replaces only its own cells" do
    inside = place(2, 2, 1, 1, erasable: true)
    new = place(2, 2, 4, 2)
    assert_equal [inside, new], placements
  end

  # 7 * (225 / 7.0) is a bit more than 225.
  test "rounding does not add a column or a row" do
    terminal = build_terminal(cols: 40, rows: 40)
    terminal.set_cell_size(9, 9)
    png = [Obentou::Graphics::Png.encode(7, 7, "\0" * 196)].pack("m0")
    terminal.feed("\e]1337;File=inline=1;width=25:#{png}\a")
    placement = terminal.screen.placements.first
    assert_equal [25, 25], [placement.cols, placement.rows]
    assert_equal [25, 24], cursor(terminal)
  end

  test "an image covers a cell that it only touches, and at least one" do
    sizes = [[10.01, 20.01], [0.000001, 0.000001]].map do |width, height|
      placement = @terminal.place_image(image(1, 1), width:, height:, move: :stay)
      [placement.cols, placement.rows]
    end
    assert_equal [[2, 2], [1, 1]], sizes
  end

  test "text after an image does not continue the text before it" do
    @terminal.feed("a")
    @terminal.place_image(image(20, 40))
    @terminal.feed("\u0301")
    assert_equal %w[a ́], screen_text(@terminal).first(2).map(&:lstrip)
  end
end
