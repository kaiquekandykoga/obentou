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

# Kitty images can begin some pixels after the corner of their first cell.
class OffsetPlacementTest < Test::Unit::TestCase
  include TerminalHelpers

  WIDTH = 10
  HEIGHT = 20
  IMAGE = Obentou::Graphics::Image.new(width: 80, height: 60, channels: 3, pixels: "")

  setup do
    @terminal = build_terminal(cols: 12, rows: 6)
    @terminal.set_cell_size(WIDTH, HEIGHT)
  end

  def placements = @terminal.screen.placements

  # Begins at the second cell of the second row. Sizes are in pixels.
  def place(offset_x, offset_y, width: 80, height: 60, **)
    @terminal.feed("\e[2;2H")
    @terminal.place_image(IMAGE, width:, height:, offset_x:, offset_y:, erasable: true, move: :stay,
                                 covered_width: width + offset_x, covered_height: height + offset_y, **)
  end

  # The points of the image that are drawn at a pixel of the grid, placed as in the renderer.
  def points_at(placements, x, y)
    placements.filter_map do |placement|
      across = (x - (placement.col * WIDTH) - placement.offset_x).fdiv(placement.width * WIDTH)
      down = (y - (placement.row * HEIGHT) - placement.offset_y).fdiv(placement.height * HEIGHT)
      next unless across.between?(0, 1) && down.between?(0, 1)

      left, top, width, height = placement.source || [0, 0, IMAGE.width, IMAGE.height]
      [left + (across * width), top + (down * height)]
    end
  end

  # Compares pixels at every distance from the edge of a cell.
  def assert_same_pixels(whole, pieces, moved: 0)
    points = (0.5..(12 * WIDTH)).step(3).to_a.product((0.5..(6 * HEIGHT)).step(7).to_a)
    wrong = points.reject do |x, y|
      expected = yield((y / HEIGHT).floor, (x / WIDTH).floor) ? points_at([whole], x, y - (moved * HEIGHT)) : []
      actual = points_at(pieces, x, y)
      expected.size == actual.size &&
        expected.flatten.zip(actual.flatten).all? { |one, other| (one - other).abs < 1e-6 }
    end
    assert_empty wrong, "pixels that differ"
  end

  test "only the pieces in the first row and column keep the offset" do
    pieces = place(4, 10).without(2, 3, 2)
    assert_equal([[1, 1, 1, 9], [2, 1, 1, 2], [2, 5, 1, 5], [3, 1, 2, 9]],
                 pieces.map { |piece| [piece.row, piece.col, piece.rows, piece.cols] })
    assert_equal([[4, 10], [4, 0], [0, 0], [4, 0]], pieces.map { |piece| [piece.offset_x, piece.offset_y] })
    expected = [[0, 0, 80, 10], [0, 10, 16, 20], [36, 10, 44, 20], [0, 30, 80, 30]]
    pieces.map(&:source).zip(expected) do |source, wanted|
      source.zip(wanted) { |one, other| assert_in_delta other, one, 1e-6 }
    end
  end

  data("both" => [4, 10], "across" => [4, 0], "down" => [0, 10], "largest" => [9, 19], "none" => [0, 0])
  test "keeps every pixel in its place for any size and part of the image" do |offset|
    [{}, { width: 73, height: 46 }, { width: 3, height: 5 },
     { source: [11, 7, 31, 23], width: 79, height: 42 }].each do |options|
      whole = place(*offset, **options)
      (1..4).to_a.product([0, 1, 4, 8, 9], [1, 2, 12]) do |row, first, count|
        pieces = whole.without(row, first, count)
        assert_same_pixels(whole, pieces) { |y, x| y != row || !x.between?(first, first + count - 1) }
      end
    end
  end

  test "can be cut again and again" do
    whole = place(4, 10, width: 73, height: 46)
    cuts = [[2, 3, 1], [1, 2, 2], [2, 5, 2], [3, 1, 1], [1, 8, 1], [2, 1, 1]]
    pieces = cuts.reduce([whole]) { |parts, cut| parts.flat_map { |part| part.without(*cut) } }
    assert_same_pixels(whole, pieces) do |y, x|
      cuts.none? { |row, first, count| y == row && x.between?(first, first + count - 1) }
    end
  end

  # Without the offset, the image would end in the cell before.
  test "shows the end of an image that only the offset moves into the last cell" do
    pieces = place(4, 0, width: 28, height: 20).without(1, 1, 3)
    assert_equal([[4, 1, 0]], pieces.map { |piece| [piece.col, piece.cols, piece.offset_x] })
    assert_in_delta 0.2, pieces[0].width, 1e-6
  end

  test "drops parts that show nothing" do
    assert_empty place(4, 0, width: 26, height: 20, covered_width: 40).without(1, 1, 3)
    assert_empty place(0, 10, width: 10, height: 10, covered_height: 40).without(1, 1, 1)
  end

  data("delete line" => ["\e[H\e[M", -1, 0..5], "delete lines" => ["\e[H\e[3M", -3, 0..5],
       "insert line" => ["\e[H\e[2L", 2, 0..5], "reverse index" => ["\e[2;5r\e[2H\eM", 1, 1..4],
       "scroll down" => ["\e[1;5r\e[2T", 2, 0..4], "scroll up in a region" => ["\e[2;5r\e[2S", -2, 1..4])
  test "a kitty image that the margins cut keeps its pixels in place" do |(sequence, count, region)|
    pixels = ["abc" * (80 * 60)].pack("m0")
    @terminal.feed("\e[2;2H\e_Ga=T,f=24,s=80,v=60,X=4,Y=10,C=1;#{pixels}\e\\")
    whole = placements.first.dup
    @terminal.feed(sequence)
    assert_equal 1, placements.size
    assert_same_pixels(whole, placements, moved: count) { |row, _| region.cover?(row) }
  end
end

# Images that scroll a region while they are placed, on a screen of 10x6 cells.
class ScrollingPlacementTest < Test::Unit::TestCase
  include TerminalHelpers

  PROTOCOLS = { "sixel" => :sixel, "iTerm2" => :iterm }.freeze
  LETTERS = "a\r\nb\r\nc\r\nd\r\ne\r\nf"

  setup do
    @terminal = build_terminal(cols: 10, rows: 6, history_limit: 20)
    @terminal.set_cell_size(10, 20)
    @terminal.feed(LETTERS)
  end

  def screen = @terminal.screen

  # Shows an image of one column that covers so many rows. Rows count from 1, as in the sequences.
  def show(protocol, rows, at:, col: 5)
    height = rows * 20
    @terminal.feed("\e[#{at};#{col + 1}H")
    case protocol
    when :sixel then @terminal.feed("\ePq\"1;1;10;#{height}#1~\e\\")
    when :iterm
      file = [Obentou::Graphics::Png.encode(10, height, "\0" * (10 * height * 4))].pack("m0")
      @terminal.feed("\e]1337;File=inline=1:#{file}\a")
    end
  end

  # Which row of an image each row of the screen and the history shows, by the
  # number of the row. Images over each other fail.
  def shown(col: 5)
    pieces = screen.placements.select { |piece| piece.col == col }
    rows = pieces.flat_map do |piece|
      first = ((piece.source || [0, 0])[1] / 20.0).round
      Array.new(piece.rows) { |index| [piece.row - screen.base + index + 1, first + index] }
    end
    assert_equal rows.map(&:first).uniq, rows.map(&:first), "images over each other"
    rows.sort.to_h
  end

  def text = screen_text(@terminal).map { |row| row[0].to_s }.join(",")
  def history = screen.history.map { |line| line.text.rstrip }

  # The region, the row of the cursor, the rows of the image, where they are
  # afterwards, the text and the history.
  regions = {
    "at the top" => ["1;3", 3, 2, { 2 => 0, 3 => 1 }, "b,c,,d,e,f", %w[a]],
    "in the middle" => ["2;4", 4, 2, { 3 => 0, 4 => 1 }, "a,c,d,,e,f", []],
    "at the bottom" => ["4;6", 6, 2, { 5 => 0, 6 => 1 }, "a,b,c,e,f,", []],
    "at the top, taller" => ["1;3", 2, 5, { -1 => 0, 0 => 1, 1 => 2, 2 => 3, 3 => 4 }, ",,,d,e,f", %w[a b c]],
    "in the middle, taller" => ["2;4", 3, 5, { 2 => 2, 3 => 3, 4 => 4 }, "a,,,,e,f", []],
    "at the bottom, taller" => ["4;6", 6, 5, { 4 => 2, 5 => 3, 6 => 4 }, "a,b,c,,,", []],
    "in the middle, from above it" => ["3;4", 1, 5, { 1 => 0, 2 => 1, 3 => 3, 4 => 4 }, "a,b,d,,e,f", []],
    "without scrolling, from above it" => ["3;4", 1, 4, { 1 => 0, 2 => 1, 3 => 2, 4 => 3 }, "a,b,c,d,e,f", []]
  }.freeze

  data(PROTOCOLS.to_a.product(regions.to_a).to_h do |(name, protocol), (place, values)|
    ["#{name} #{place}", [protocol, *values]]
  end)
  test "an image scrolls a region as text does" do |(protocol, region, row, rows, expected, letters, lost)|
    @terminal.feed("\e[#{region}r")
    show(protocol, rows, at: row)
    assert_equal [expected, letters, lost], [shown, text, history]
    assert_equal region[-1].to_i, screen.y + 1
  end

  # Rows that scroll there do not get into the history.
  between = {
    "at the lower margin" => ["1;6", 6, 2, { 5 => 0, 6 => 1 }],
    "taller than the screen" => ["1;6", 5, 8, { 1 => 2, 2 => 3, 3 => 4, 4 => 5, 5 => 6, 6 => 7 }],
    "in a region at the top" => ["1;3", 3, 2, { 2 => 0, 3 => 1 }],
    "in a region in the middle" => ["2;4", 4, 2, { 3 => 0, 4 => 1 }],
    "without scrolling" => ["1;6", 2, 2, { 2 => 0, 3 => 1 }]
  }.freeze

  data(PROTOCOLS.to_a.product(between.to_a).to_h do |(name, protocol), (place, values)|
    ["#{name} #{place}", [protocol, *values]]
  end)
  test "an image scrolls between side margins" do |(protocol, region, row, rows, expected)|
    @terminal.feed("\e[?69h\e[4;8s\e[#{region}r")
    show(protocol, rows, at: row)
    assert_equal [expected, "a,b,c,d,e,f", []], [shown, text, history]
  end

  data(PROTOCOLS.to_a.product(%w[1;5 2;5], [1, 8]).to_h { |values| [values.flatten.join(" "), values] })
  test "an image beside the side margins scrolls nothing" do |((_, protocol), region, col)|
    @terminal.feed("\e[?69h\e[4;8s\e[#{region}r")
    show(protocol, 4, at: 5, col:)
    assert_equal [{ 5 => 0, 6 => 1 }, "a,b,c,d,e,f", []], [shown(col:), text, history]
  end

  data(PROTOCOLS)
  test "older images scroll with their text" do |protocol|
    show(protocol, 2, at: 3, col: 7)
    @terminal.feed("\e[2;5r")
    show(protocol, 3, at: 5)
    assert_equal [{ 2 => 1 }, { 3 => 0, 4 => 1, 5 => 2 }, "a,d,e,,,f"], [shown(col: 7), shown, text]
  end

  data(PROTOCOLS)
  test "an image does not replace those below the region that it scrolls" do |protocol|
    show(protocol, 1, at: 5)
    @terminal.feed("\e[2;4r")
    show(protocol, 3, at: 4)
    assert_equal({ 2 => 0, 3 => 1, 4 => 2, 5 => 0 }, shown)
  end

  # There is no line feed that scrolls there.
  data(PROTOCOLS)
  test "an image below the region ends with the screen" do |protocol|
    @terminal.feed("\e[1;3r")
    show(protocol, 4, at: 5)
    assert_equal [{ 5 => 0, 6 => 1 }, "a,b,c,d,e,f", 5], [shown, text, screen.y]
    @terminal.feed("\e[r\e[6;1H\n\n")
    assert_equal({ 3 => 0, 4 => 1 }, shown)
  end

  videos = { "as tall as the region" => ["2;4", 4, 3], "taller than the region" => ["2;4", 4, 8],
             "at the bottom of the screen" => ["4;6", 6, 5], "from above the region" => ["3;4", 1, 6] }.freeze

  # Each picture scrolls the one before it, and covers what is left of that.
  data(PROTOCOLS.to_a.product(videos.to_a).to_h do |(name, protocol), (place, values)|
    ["#{name} #{place}", [protocol, *values]]
  end)
  test "a picture of a video replaces the one before it" do |(protocol, region, row, rows)|
    @terminal.feed("\e[#{region}r")
    show(protocol, rows, at: row)
    first = shown
    5.times do
      show(protocol, rows, at: row)
      assert_equal first, shown
    end
  end

  data(PROTOCOLS)
  test "the pictures of a video on the last row do not pile up" do |protocol|
    @terminal = build_terminal(cols: 10, rows: 6, history_limit: 0)
    @terminal.set_cell_size(10, 20)
    counts = Array.new(8) do
      show(protocol, 3, at: 6)
      screen.placements.size
    end
    assert_equal [1, 2, 3], counts.uniq
  end
end

# Images of a thousand rows, which need only a few bytes.
class TallImageTest < Test::Unit::TestCase
  include TerminalHelpers

  ROWS = 1000
  # The number is the column of the cursor afterwards.
  IMAGES = {
    "sixel" => ["\ePq\"1;1;1;#{ROWS * 10}#1~\e\\", 2],
    "iTerm2" => ["\e]1337;File=inline=1;width=1;height=#{ROWS};preserveAspectRatio=0:" \
                 "#{[Obentou::Graphics::Png.encode(1, 1, "\0" * 4)].pack("m0")}\a", 3],
    "kitty" => ["\e_Ga=T,f=24,s=1,v=1,c=1,r=#{ROWS},q=2;YWJj\e\\", 3]
  }.freeze
  LETTERS = "a\r\nb\r\nc\r\nd\e[2;3H"

  def build(history_limit)
    build_terminal(cols: 10, rows: 4, history_limit:).tap do |terminal|
      terminal.set_cell_size(10, 10)
      terminal.feed(LETTERS)
    end
  end

  def text(terminal)
    [terminal.screen.base, screen_text(terminal), terminal.screen.history.map { |line| line.text.rstrip }]
  end

  data(IMAGES)
  test "costs little when the history cannot keep its rows" do |(image, _)|
    terminal = build(10)
    terminal.feed("\e[2J\e[H#{image}") # Loads what is only allocated once, and fills the history.
    before = GC.stat(:total_allocated_objects)
    terminal.feed(image)
    assert_operator GC.stat(:total_allocated_objects) - before, :<, ROWS
  end

  data(IMAGES.to_a.product([0, 10, 2000]).to_h do |(name, values), limit|
    ["#{name}, history of #{limit}", [*values, limit]]
  end)
  test "scrolls the text as its rows do" do |(image, column, limit)|
    terminal = build(limit)
    terminal.feed(image)
    expected = build(limit)
    expected.feed("\n" * (ROWS - 1))
    assert_equal text(expected), text(terminal)
    assert_equal [column, 3], cursor(terminal)
  end

  data(IMAGES)
  test "stays where it began, and ends in the row of the cursor" do |(image, _)|
    terminal = build(2000)
    terminal.feed(image)
    placement = terminal.screen.placements.first
    assert_equal [1, 2, 1, ROWS], [placement.row, placement.col, placement.cols, placement.rows]
    assert_equal terminal.screen.base + 3, placement.last_row
  end
end
