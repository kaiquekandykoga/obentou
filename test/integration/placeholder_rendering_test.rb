# frozen_string_literal: true

require "test_helper"
require "renderer_helpers"

# Images in place of the Unicode placeholders of the kitty graphics protocol.
class PlaceholderRenderingTest < Test::Unit::TestCase
  include RendererHelpers

  Placeholder = Obentou::Graphics::Placeholder
  # One for each cell of an image of 4 by 2 cells.
  COLORS = [[0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00], [0xFF00FF, 0x00FFFF, 0x123456, 0x808080]].freeze

  setup do
    @background = @terminal.palette.background
  end

  # Stores an image whose cells have a color each.
  def store_cells
    width = @fonts.cell_width
    height = @fonts.cell_height
    store(picture(width * 4, height * 2, channels: 3) do |x, y|
      [16, 8, 0].map { |shift| (COLORS[y / height][x / width] >> shift) & 0xFF }
    end, cols: 4, rows: 2)
  end

  def store(image, cols:, rows:, id: 1)
    @terminal.feed("\e_Ga=T,U=1,q=2,f=24,i=#{id},c=#{cols},r=#{rows},s=#{image.width},v=#{image.height};" \
                   "#{[image.pixels].pack("m0")}\e\\")
  end

  # The placeholders for some cells of the image, at a cell of the screen.
  def show(col, row, cols: 0..3, rows: 0..1, style: "38;5;1")
    rows.each_with_index do |image_row, index|
      text = cols.map { |image_col| [Placeholder::CODEPOINT, *numbers(image_row, image_col)].pack("U*") }.join
      @terminal.feed("\e[#{row + index + 1};#{col + 1}H\e[#{style}m#{text}\e[m")
    end
  end

  def numbers(*values) = values.map { |value| Placeholder::DIACRITICS[value] }

  # The only color of every cell, or :mixed.
  def grid(cols, rows)
    rows.map { |row| cols.map { |col| cell_colors(col, row).uniq.then { |found| found.one? ? found[0] : :mixed } } }
  end

  test "shows an image in the cells of its text, and nothing of the text" do
    store_cells
    @terminal.feed("\e[2;2HX")
    show(2, 1)
    @terminal.feed("\e[2;7HX")
    draw
    expected = COLORS.map { |colors| [@background, *colors, @background] }
    expected[0][0] = expected[0][-1] = :mixed
    assert_equal expected, grid(1..6, 1..2)
    assert_equal [[@background] * 6] * 2, grid(1..6, [0, 3])
  end

  test "text beside an image looks as it does without one" do
    letters = lambda do
      @terminal.feed("\e[1;1H=>\e[1;7H=>")
      draw
      [0, 1, 6, 7].map { |col| cell_colors(col, 0) }
    end
    before = letters.call
    store_cells
    show(2, 0)
    assert_equal before, letters.call
  end

  test "a part of the text shows the same part of the image" do
    store_cells
    show(5, 2, cols: 1..2, rows: 1..1)
    draw
    assert_equal [[@background, *COLORS[1][1..2], @background]], grid(4..7, [2])
    assert_equal [[@background] * 4] * 2, grid(4..7, [1, 3])
  end

  test "is over the background of its cells, and under their selection and cursor" do
    store(picture(@fonts.cell_width, @fonts.cell_height, channels: 3) { [0, 0, 255] }, cols: 3, rows: 1)
    show(0, 0, cols: 0..2, rows: 0..0, style: "38;5;1;42;4;9")
    draw
    assert_equal [[@terminal.palette[2], 0x0000FF, @terminal.palette[2]]], grid(0..2, [0])
    draw(selection: [[0, 1, 1]])
    assert_equal [[@terminal.palette[2], @terminal.palette.selection]], grid(0..1, [0])
    @terminal.feed("\e[?25h\e[1;2H")
    draw(cursor: true, focused: true)
    assert_equal [[@terminal.palette.cursor]], grid([1], [0])
  end

  test "text is over an image that reaches below it" do
    store_cells
    show(0, 0)
    @terminal.place_image(solid(0, 0, 0), width: 1, height: 1, z: -2, move: :stay)
    @terminal.feed("\e[1;2H\e[38;2;1;2;3m█")
    draw
    assert_equal [[COLORS[0][0], 0x010203, *COLORS[0][2..]], COLORS[1]], grid(0..3, 0..1)
  end

  test "follows its text into the history, also when only a part is visible" do
    store_cells
    show(1, 0)
    @terminal.feed("\e[5;1H#{"\r\n" * 3}")
    draw
    assert_equal [@background], grid(0..19, 0..4).flatten.uniq
    @terminal.screen.scroll_viewport(2)
    draw
    assert_equal [COLORS[1], [@background] * 4], grid(1..4, 0..1)
    @terminal.screen.scroll_viewport(1)
    draw
    assert_equal COLORS, grid(1..4, 0..1)
  end

  test "without a stored image, there is just the background" do
    show(1, 0, style: "38;5;1;4;9;53;42")
    draw
    assert_equal [[@background, *([@terminal.palette[2]] * 4), @background]] * 2, grid(0..5, 0..1)
    store_cells
    draw
    assert_equal COLORS, grid(1..4, 0..1)
    @terminal.feed("\e_Ga=d,d=I,i=1,q=2\e\\")
    draw
    assert_equal [@terminal.palette[2]], grid(1..4, 0..1).flatten.uniq
  end

  test "reads the text once for each frame" do
    store_cells
    show(0, 0)
    count = 0
    placements = @terminal.shown_placements
    @terminal.define_singleton_method(:shown_placements) { placements.tap { count += 1 } }
    draw
    assert_equal 1, count
  end

  # The highest difference of a channel to the picture before, outside of one cell.
  def difference(before, col, row)
    now = @image.pixels.unpack("C*")
    before.unpack("C*").zip(now).each_slice(WIDTH * 4).with_index.map do |pixels, y|
      pixels = pixels.each_slice(@fonts.cell_width * 4).to_a
      pixels.delete_at(col) if y / @fonts.cell_height == row
      pixels.flatten(1).map { |one, other| (one - other).abs }.max
    end.max
  end

  data("enlarged" => [8, 6], "a bit enlarged" => [40, 30], "reduced" => [331, 251])
  test "the pieces around a pane look like the whole image" do |(width, height)|
    store(picture(width, height, channels: 3) { |x, y| [x * 255 / width, y * 255 / height, x.odd? ? 255 : 0] },
          cols: 12, rows: 3)
    show(0, 0, cols: 0..11, rows: 0..2)
    draw
    before = @image.pixels
    @terminal.feed("\e[2;6H ")
    assert_equal 4, @terminal.shown_placements.size
    draw
    assert_equal [[@background]], grid([5], [1])
    assert_operator difference(before, 5, 1), :<=, 1
  end

  test "a piece has nothing of what the pane hides" do
    image = picture(8, 4, channels: 3) { |x, _| x < 4 ? [255, 0, 0] : [0, 0, 255] }
    store(image, cols: 8, rows: 2)
    show(0, 0, cols: 0..3)
    draw
    assert_equal [0xFF0000], grid(0..3, 0..1).flatten.uniq
  end
end
