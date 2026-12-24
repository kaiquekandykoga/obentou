# frozen_string_literal: true

require "test_helper"

# Draws in a window that is never shown and looks at the pixels.
module RendererHelpers
  WIDTH = 400
  HEIGHT = 200

  def self.included(test_case) = test_case.extend(SharedWindow)

  # Opening a window is slow: the tests of a class use the same one.
  module SharedWindow
    attr_reader :window, :renderer, :fonts, :problem

    def startup
      @window = Obentou::Window.new(width: WIDTH, height: HEIGHT, title: "test", hidden: true)
      @fonts = Obentou::Font::Collection.new(size: 20)
      @renderer = Obentou::Gpu::Renderer.new
    rescue Obentou::Error => e
      @problem = e.message
    end

    def shutdown
      @window&.close
    end
  end

  def setup
    problem = self.class.problem
    flunk(problem) if problem && ENV["OBENTOU_REQUIRE_DISPLAY"]
    omit(problem) if problem
    @fonts = self.class.fonts
    @terminal = Obentou::Terminal.new(cols: 20, rows: 5)
    @terminal.set_cell_size(@fonts.cell_width, @fonts.cell_height)
    @terminal.feed("\e[?25l")
  end

  def draw(**)
    view = Obentou::Gpu::View.new(width: WIDTH, height: HEIGHT, **)
    renderer = self.class.renderer
    renderer.fonts = @fonts
    @image = renderer.capture(@terminal, view)
  end

  # The color of the pixel in the middle of a cell.
  def cell(col, row)
    x = ((col + 0.5) * @fonts.cell_width).to_i
    y = ((row + 0.5) * @fonts.cell_height).to_i
    pixel(x, y)
  end

  def pixel(x, y)
    red, green, blue = @image.pixels.byteslice(((y * WIDTH) + x) * 4, 3).bytes
    Obentou::Color.rgb(red, green, blue)
  end

  def cell_colors(col, row)
    xs = (0...@fonts.cell_width).map { |x| x + (col * @fonts.cell_width) }
    ys = (0...@fonts.cell_height).map { |y| y + (row * @fonts.cell_height) }
    xs.product(ys).map { |x, y| pixel(x, y) }
  end

  # An image from the colors of its pixels.
  def picture(width, height, channels: 4, &color)
    pixels = Array.new(height) { |y| Array.new(width) { |x| color.call(x, y) } }.flatten
    Obentou::Graphics::Image.new(width:, height:, channels:, pixels: pixels.pack("C*"))
  end

  def solid(*color) = picture(1, 1, channels: 3) { color }

  # Runs the block with other fonts.
  def with_fonts(**)
    fonts = @fonts
    @fonts = Obentou::Font::Collection.new(**)
    yield
  ensure
    @fonts.close
    @fonts = fonts
    @fonts.start_over # The other fonts have replaced its glyphs on the texture.
  end

  # Uses an atlas with room for only a few glyphs.
  def with_small_atlas(size: 20, atlas_size: 64, &) = with_fonts(size:, atlas_size:, &)

  # How many calls draw a frame.
  def draw_calls(**)
    count = 0
    library = Obentou::Native::Gl
    original = library.method(:draw_arrays_instanced)
    library.define_singleton_method(:draw_arrays_instanced) { |*values| original.call(*values).tap { count += 1 } }
    draw(**)
    count
  ensure
    library.define_singleton_method(:draw_arrays_instanced, original)
  end
end

class RendererTest < Test::Unit::TestCase
  include RendererHelpers

  test "draws the window background" do
    draw
    assert_equal @terminal.palette.background, cell(10, 3)
    assert_equal @terminal.palette.background, pixel(WIDTH - 1, HEIGHT - 1)
  end

  test "draws cell backgrounds in true color" do
    @terminal.feed("\e[2;3H\e[48;2;10;200;30m \e[0m")
    draw
    assert_equal 0x0ac81e, cell(2, 1)
    assert_equal @terminal.palette.background, cell(3, 1)
  end

  test "draws text in its color" do
    @terminal.feed("\e[38;2;255;0;0m█X")
    draw
    assert_equal 0xff0000, cell(0, 0)
    assert_operator cell_colors(1, 0).uniq.size, :>, 2
  end

  test "draws again only what changed" do
    @terminal.feed("a\r\nb")
    draw
    rows = @terminal.screen.lines.map(&:cache)
    @terminal.feed("c")
    draw
    assert_same rows[0], @terminal.screen.lines[0].cache
    assert_not_same rows[1], @terminal.screen.lines[1].cache
  end

  test "draws images below and above the text" do
    @terminal.feed("\e[31m█\e[H")
    blue = Obentou::Graphics::Image.new(width: 2, height: 2, channels: 3, pixels: "\x00\x00\xFF".b * 4)
    size = { width: @fonts.cell_width * 2, height: @fonts.cell_height * 2 }
    @terminal.place_image(blue, **size, z: -1, move: :stay)
    draw
    assert_equal @terminal.palette[1], cell(0, 0)
    assert_equal 0x0000ff, cell(1, 1)
    @terminal.place_image(blue, **size, z: 1, move: :stay)
    draw
    assert_equal 0x0000ff, cell(0, 0)
  end

  test "draws the later of two images with the same z above the other" do
    (2..20).each do |count|
      @terminal.feed("\e[2J")
      # One image that is below the others makes a sort mix them up.
      count.times do |index|
        pixels = [index, 0, 200].pack("C3")
        image = Obentou::Graphics::Image.new(width: 1, height: 1, channels: 3, pixels:)
        @terminal.feed("\e[1;#{index + 1}H")
        @terminal.place_image(image, width: @fonts.cell_width * 20, height: @fonts.cell_height, move: :stay,
                                     z: index == count - 1 ? 1 : 2)
      end
      draw
      assert_equal Obentou::Color.rgb(count - 2, 0, 200), pixel((@fonts.cell_width * 20) - 1, 0), "#{count} images"
    end
  end

  data("block" => [2, true], "underline" => [4, true], "bar" => [6, true], "outline" => [2, false])
  test "draws the cursor over all of a wide character, also from its second half" do |(shape, focused)|
    @terminal.feed("\e[?25h\e[#{shape} q\e[1;19H弁")
    assert_equal 19, @terminal.screen.x
    draw(cursor: true, focused:)
    second_half = @image.pixels
    @terminal.feed("\e[1;19H")
    draw(cursor: true, focused:)
    assert_true second_half == @image.pixels, "the cursor covers only a half"
  end

  test "draws the cursor over the text" do
    @terminal.palette.cursor = 0x00ff00
    @terminal.feed("\e[?25h\e[1;2H")
    draw(cursor: true)
    assert_equal 0x00ff00, cell(1, 0)
    draw(cursor: true, focused: false)
    assert_equal @terminal.palette.background, cell(1, 0)
    draw(cursor: false)
    assert_equal @terminal.palette.background, cell(1, 0)
  end

  test "hides secret text under the cursor too" do
    @terminal.feed("\e[?25h")
    draw(cursor: true)
    empty = @image.pixels
    @terminal.feed("\e[8mW\e[H")
    draw(cursor: true)
    assert_true empty == @image.pixels, "the hidden character is visible"
    @terminal.feed("\e[0mW\e[H")
    draw(cursor: true)
    assert_false empty == @image.pixels
  end

  test "highlights the selection" do
    @terminal.palette.selection = 0x334455
    draw(selection: [[1, 2, 3]])
    assert_equal [@terminal.palette.background, 0x334455, 0x334455], [cell(1, 1), cell(2, 1), cell(4, 1)]
  end

  test "hides blinking text half of the time" do
    @terminal.feed("\e[5;31m█")
    draw(blink: true)
    assert_equal @terminal.palette[1], cell(0, 0)
    draw(blink: false)
    assert_equal @terminal.palette.background, cell(0, 0)
  end

  test "shows the frames of an animation" do
    frames = [["\xFF\x00\x00\xFF".b, 100], ["\x00\xFF\x00\xFF".b, 100]].map do |pixels, delay|
      Obentou::Graphics::Frame.new(pixels:, delay:)
    end
    image = Obentou::Graphics::Image.new(width: 1, height: 1, channels: 4, frames:)
    @terminal.place_image(image, width: 40, height: 40)
    draw(time: 1000)
    assert_equal 0xff0000, cell(0, 0)
    assert_equal 100, self.class.renderer.next_frame_in
    draw(time: 1100)
    assert_equal 0x00ff00, cell(0, 0)
  end

  # Every character once, enough to fill the screen.
  LETTERS = [*"A".."Z", *"a".."z", *"À".."Ö", *"Ø".."ö", *"ø".."ÿ"].first(100).join.freeze

  def cells_of_screen = (0...20).to_a.product((0...5).to_a).map { |col, row| cell_colors(col, row) }

  test "leaves out the glyphs that do not fit on the atlas" do
    @terminal.feed(LETTERS)
    draw
    expected = cells_of_screen
    with_small_atlas { draw }
    empty = [@terminal.palette.background]
    missing, drawn = expected.zip(cells_of_screen).partition { |_, actual| actual.uniq == empty }
    assert_not_empty missing
    assert_operator drawn.size, :>, 5
    assert_true drawn.all? { |wanted, actual| wanted == actual }, "a glyph is garbled"
  end

  test "is complete again after a screen that did not fit on the atlas" do
    simple = "\e[H\e[2JABC\r\nxyz\r\nþÿ"
    @terminal.feed(simple)
    draw
    expected = @image.pixels
    with_small_atlas do
      @terminal.feed("\e[H#{LETTERS}")
      draw
      @terminal.feed(simple)
      draw
      assert_true expected == @image.pixels, "the simple screen is incomplete"
    end
  end

  test "is complete again when only some rows of a crowded screen change" do
    crowded = "\e[H#{LETTERS[0, 88]}"
    @terminal.feed("#{crowded}\e[H\e[4M")
    draw
    expected = @image.pixels
    with_small_atlas do
      @terminal.feed(crowded)
      draw
      @terminal.feed("\e[H\e[4M")
      draw
      assert_true expected == @image.pixels, "a row kept its missing glyphs"
    end
  end

  test "starts over once when a screen does not fit on the atlas, and then waits for a change" do
    with_small_atlas do
      @terminal.feed("\e[?25h#{LETTERS}")
      generation = @fonts.generation
      draw
      assert_equal generation + 1, @fonts.generation
      rows = @terminal.screen.lines.map(&:cache)
      draw(cursor: true)
      draw(cursor: true, blink: false)
      assert_equal generation + 1, @fonts.generation
      assert_true(rows.zip(@terminal.screen.lines).all? { |row, line| row.equal?(line.cache) })
    end
  end

  test "makes room on the atlas for text that is not finished" do
    preedit = "stuvwxyz"
    @terminal.feed("ab")
    draw(preedit:)
    expected = @image.pixels
    with_small_atlas do
      older = "ABCDEFGHIJKLMNOP"
      (0..older.length).each do |count|
        @fonts.start_over
        older[0, count].each_char { |char| @fonts.glyphs(char.ord, 0) }
        draw(preedit:)
        assert_true expected == @image.pixels, "garbled after #{count} older glyphs"
      end
    end
  end

  test "makes room on the atlas for the character under the cursor" do
    @terminal.feed("\e[?25h\e[4:3m==\e[0m\e[H")
    draw(cursor: true)
    expected = @image.pixels
    with_small_atlas do
      LETTERS.each_char { |char| @fonts.glyphs(char.ord, 0) }
      draw(cursor: true)
      assert_true expected == @image.pixels
    end
  end

  data("wide" => ["弁当", 19, 16], "narrow" => ["abc", 18, 17], "fits" => ["abc", 17, 17],
       "too long" => ["x" * 30, 10, 0])
  test "keeps text that is not finished inside the screen" do |(preedit, column, expected)|
    pictures = [column, expected].map do |start|
      @terminal.feed("\e[1;#{start + 1}H")
      draw(preedit:)
      @image.pixels
    end
    assert_true pictures[0] == pictures[1], "does not start in column #{expected}"
    assert_not_equal [@terminal.palette.background], cell_colors(expected, 0).uniq
  end

  test "draws text that is too large for the atlas" do
    @terminal.feed("\e[?25h\e[4:3mW\e[H")
    with_small_atlas(size: 100, atlas_size: 32) do
      assert_nothing_raised { draw(cursor: true) }
      assert_nothing_raised { draw(preedit: "W") }
    end
  end

  test "dims a color emoji with the text around it" do
    @terminal.palette.background = 0x000000
    @terminal.feed("🍱")
    draw
    omit("no color font here") if @fonts.glyphs("🍱".ord, 0).none?(&:color)
    bright = cell_colors(0, 0)
    @terminal.feed("\e[H\e[2m🍱")
    draw
    channels = ->(colors) { colors.flat_map { |color| [color >> 16, (color >> 8) & 0xFF, color & 0xFF] } }
    channels.call(bright).zip(channels.call(cell_colors(0, 0))) { |full, dim| assert_in_delta full / 2.0, dim, 2 }
  end

  test "the end of unfinished text that is too long for the screen is visible" do
    pictures = ["#{"x" * 30}弁#{"ab" * 9}", "弁#{"ab" * 9}"].map do |preedit|
      draw(preedit:)
      @image.pixels
    end
    assert_true pictures[0] == pictures[1], "the end is cut off"
  end

  test "draws a selection of any height with one call" do
    selection = (0...5).map { |row| [row, row, 2] }
    assert_equal draw_calls(selection: selection.first(1)), draw_calls(selection:)
    @terminal.palette.selection = 0x334455
    draw(selection:)
    selection.each do |row, column, _|
      assert_equal [0x334455] * 2, [cell(column, row), cell(column + 1, row)]
      assert_equal @terminal.palette.background, cell(column + 2, row)
    end
  end

  test "reports no OpenGL errors" do
    @terminal.place_image(solid(1, 2, 3), width: 9, height: 9, z: -2_000_000_000)
    @terminal.feed("text \e[4:3mcurly\e[0m 弁当 🍱 == =>")
    draw(cursor: true, preedit: "べ")
    assert_equal 0, Obentou::Native::Gl.get_error
  end
end

class RendererCursorTest < Test::Unit::TestCase
  include RendererHelpers

  def draw_cursor(text, focused: true)
    @terminal.feed("\e[?25h\e[2J\e[H#{text}\e[H")
    draw(cursor: true, focused:)
  end

  data("underline" => ["4", :underline_y], "strike" => ["9", nil], "overline" => ["53", 0], "curly" => ["4:3", nil],
       "colored" => ["4;58:5:1", :underline_y])
  test "the block cursor shows the lines of its cell" do |(params, y)|
    @terminal.palette.cursor = 0x00ff00
    draw_cursor(" ")
    assert_equal [0x00ff00], cell_colors(0, 0).uniq
    draw_cursor("\e[#{params}m \e[0m")
    assert_operator cell_colors(0, 0).uniq.size, :>, 1
    y = @fonts.public_send(y) if y.is_a?(Symbol)
    assert_equal @terminal.palette.background, pixel(0, y) if y
  end

  test "the block cursor shows the lines under all of a wide character" do
    draw_cursor("\e[4m弁")
    row = (0...(@fonts.cell_width * 2)).map { |x| pixel(x, @fonts.underline_y) }
    assert_equal [@terminal.palette.background], row.uniq
  end

  data("block" => [2, true], "underline" => [4, true], "bar" => [6, true], "outline" => [2, false])
  test "the cursor is visible on a background of its own color" do |(shape, focused)|
    @terminal.palette.cursor = @terminal.palette.foreground
    @terminal.feed("\e[#{shape} q")
    draw_cursor("\e[7mX ", focused:)
    with_cursor = cell_colors(0, 0)
    draw(cursor: false)
    assert_not_equal with_cursor, cell_colors(0, 0)
    corners = with_cursor.values_at(0, -1)
    assert_include corners, @terminal.palette.background
  end

  test "blinking text is hidden under the cursor too" do
    draw_cursor(" ")
    empty = @image.pixels
    draw_cursor("\e[5;9mW\e[0m")
    assert_false empty == @image.pixels
    draw(cursor: true, blink: false)
    assert_true empty == @image.pixels, "the character does not blink"
  end

  test "the bar cursor leaves a part of a narrow cell" do
    fonts = @fonts
    (4..8).each do |size|
      @fonts = Obentou::Font::Collection.new(size:)
      @terminal.feed("\e[6 q")
      draw_cursor(" ")
      assert_equal 2, cell_colors(0, 0).uniq.size, "size #{size}"
      @fonts.close
    end
  ensure
    @fonts = fonts
    @fonts.start_over
  end

  test "the character under a cursor in the color of the window is visible" do
    @terminal.palette.cursor = @terminal.palette.background
    draw_cursor("\e[48;2;0;0;255mX")
    colors = cell_colors(0, 0)
    assert_include colors, @terminal.palette.background
    assert_include colors, 0x0000ff
  end

  # The font draws a character that is wider and higher than its cell.
  def with_large_glyph
    fonts = @fonts
    width = fonts.cell_width
    height = fonts.cell_height
    large = fonts.glyphs("█".ord, 0).first
    glyphs = [large.with(x: width / 2), large.with(y: height / 2)]
    @fonts = fonts.dup
    @fonts.define_singleton_method(:glyphs) { |char, variant| char == "W".ord ? glyphs : super(char, variant) }
    yield
  ensure
    @fonts = fonts
  end

  test "the block cursor leaves the parts of a character outside of its cell as they are" do
    with_large_glyph do
      draw_cursor("W")
      assert_equal @terminal.palette.background, cell(0, 0)
      assert_equal @terminal.palette.foreground, pixel(@fonts.cell_width + 1, 1)
      assert_equal @terminal.palette.foreground, pixel(1, @fonts.cell_height + 1)
    end
  end
end

class RendererImageTest < Test::Unit::TestCase
  include RendererHelpers

  # The pixels of a part of the picture, starting in its top left corner.
  def colors_of(width, height) = (0...width).to_a.product((0...height).to_a).map { |x, y| pixel(x, y) }.uniq

  test "a scaled image has no dark edge around what is transparent" do
    @terminal.palette.background = 0xffffff
    image = picture(8, 8) { |x, y| x.between?(2, 5) && y.between?(2, 5) ? [255] * 4 : [0] * 4 }
    @terminal.place_image(image, width: 100, height: 100)
    draw
    assert_equal([0xffffff], colors_of(100, 100))
  end

  test "a scaled image fades from opaque to transparent" do
    @terminal.palette.background = 0x000000
    @terminal.place_image(picture(2, 1) { |x, _| x.zero? ? [255] * 4 : [0] * 4 }, width: 100, height: 40)
    draw
    levels = (0...100).map { |x| pixel(x, 0) & 0xFF }
    assert_equal [255, 0], [levels.first, levels.last]
    assert_equal levels.sort.reverse, levels
    assert_in_delta 128, levels[50], 4
  end

  test "a part of an image has nothing of what is next to it" do
    image = picture(8, 8, channels: 3) { |x, y| x < 4 && y < 4 ? [255, 0, 0] : [0, 0, 255] }
    @terminal.place_image(image, width: 100, height: 100, source: [0, 0, 4, 4])
    draw
    assert_equal([0xff0000], colors_of(100, 100))
    @terminal.feed("\e[2J\e[H")
    @terminal.place_image(image, width: 100, height: 100, source: [4, 0, 4, 8])
    draw
    assert_equal([0x0000ff], colors_of(100, 100))
  end

  # Neighbours have very different colors.
  def stripes = picture(8, 8, channels: 3) { |x, y| [x * 36, x.odd? ? 255 : 0, y * 36] }

  # The highest difference between a channel of the two pictures, outside of the given cells of the first row.
  def difference(before, after, hole)
    (0...(@fonts.cell_height * 2)).to_a.product((0...WIDTH).to_a).filter_map do |y, x|
      next if y < @fonts.cell_height && hole.include?(x / @fonts.cell_width)

      offset = ((y * WIDTH) + x) * 4
      before.byteslice(offset, 3).bytes.zip(after.byteslice(offset, 3).bytes).map { |a, b| (a - b).abs }.max
    end.max
  end

  # Of 8 pixels in 20 cells, a cell shows 0.4.
  data("middle" => [[7, 3]], "less than a pixel at the left" => [[1, 2]], "less than a pixel at the right" => [[18, 1]],
       "less than a pixel in the middle" => [[4, 1], [6, 3]], "at the edge of a pixel" => [[5, 5]])
  test "the rest of an image looks the same after text has replaced a part" do |holes|
    placement = @terminal.place_image(stripes, width: @fonts.cell_width * 20, height: @fonts.cell_height * 2,
                                               move: :stay, erasable: true)
    draw
    before = @image.pixels
    pieces = holes.reduce([placement]) do |rest, (first, count)|
      rest.flat_map { |piece| piece.without(placement.row, first, count) }
    end
    @terminal.screen.placements.replace(pieces)
    draw
    holes.map(&:first).each { |col| assert_equal @terminal.palette.background, cell(col, 0) }
    hole = holes.flat_map { |first, count| [*first...(first + count)] }
    assert_operator difference(before, @image.pixels, hole), :<=, 1
  end

  data("inside of pixels" => [2.5, 3.2, [2, 3, 4, 5]], "less than a pixel" => [2.2, 0.5, [2]],
       "a bit too long" => [1, 2.0000002, [1, 2]], "a bit too early" => [2.9999998, 2, [3, 4]],
       "whole" => [1, 2, [1, 2]])
  test "a part of an image shows only the pixels that it touches" do |(left, width, columns)|
    # The last one is blue, the others are green, and what must not be seen is red.
    image = picture(8, 1, channels: 3) do |x, _|
      next [255, 0, 0] unless columns.include?(x)

      x == columns.last ? [0, 0, 255] : [0, 255, 0]
    end
    @terminal.place_image(image, width: 160, height: 10, source: [left, 0, width, 1])
    draw
    assert_equal([0], colors_of(160, 10).map { |color| color >> 16 }.uniq)
    assert_equal 0x0000ff, pixel(159, 0)
  end

  test "a fine line is visible in an image that is much smaller than its picture" do
    stripes = picture(120, 120, channels: 3) { |x, _| x % 4 == 3 ? [0] * 3 : [255] * 3 }
    { 30 => 191, 60 => 191, 40 => 191 }.each do |size, average|
      @terminal.feed("\e[2J\e[H")
      @terminal.place_image(stripes, width: size, height: size)
      draw
      levels = (0...size).map { |x| pixel(x, 5) & 0xFF }
      assert_in_delta average, levels.sum / size.to_f, 3, "#{size} pixels"
      assert_operator levels.max - levels.min, :<=, 130, "#{size} pixels"
    end
  end

  # Draws with a graphics card that takes only textures of this size.
  def draw_with_limit(limit)
    renderer = self.class.renderer
    images = renderer.instance_variable_get(:@images)
    renderer.instance_variable_set(:@images, Obentou::Gpu::ImageTextures.new(size_limit: limit))
    draw
  ensure
    renderer.instance_variable_set(:@images, images)
  end

  test "an image that is larger than a texture can be is drawn with fewer pixels" do
    colors = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0]]
    image = picture(16, 12, channels: 3) { |x, y| colors[(x / 8) + (y / 6 * 2)] }
    @terminal.place_image(image, width: 160, height: 60)
    draw_with_limit(8)
    corners = [pixel(2, 2), pixel(157, 2), pixel(2, 57), pixel(157, 57)]
    assert_equal [0xff0000, 0x00ff00, 0x0000ff, 0xffff00], corners
    @terminal.feed("\e[2J\e[H")
    @terminal.place_image(image, width: 160, height: 60, source: [8, 6, 8, 6])
    draw_with_limit(8)
    assert_equal([0xffff00], colors_of(160, 60))
  end

  test "no texture is larger than the limit of the graphics card" do
    sizes = []
    library = Obentou::Native::Gl
    original = library.method(:tex_image2d)
    library.define_singleton_method(:tex_image2d) { |*values| original.call(*values).tap { sizes.push(*values[3, 2]) } }
    textures = Obentou::Gpu::ImageTextures.new(size_limit: 8)
    [[17, 3], [8, 8], [2, 30]].each { |width, height| textures.prepare([picture(width, height) { [255] * 4 }], 0) }
    assert_operator sizes.max, :<=, 8
    assert_equal 6, sizes.size
    assert_equal 0, library.get_error
  ensure
    library.define_singleton_method(:tex_image2d, original)
    textures&.prepare([], 0)
  end

  test "an image in its own size keeps its pixels" do
    image = picture(16, 16, channels: 3) { |x, y| [x * 16, y * 16, (x + y).odd? ? 255 : 0] }
    @terminal.place_image(image, width: 16, height: 16)
    draw
    expected = (0...16).to_a.product((0...16).to_a).map { |x, y| Obentou::Color.rgb(x * 16, y * 16, (x + y) % 2 * 255) }
    assert_equal(expected, (0...16).to_a.product((0...16).to_a).map { |x, y| pixel(x, y) })
  end

  # The first column and the first row with a pixel of a blue image, and the numbers of such columns and rows.
  def blue_area
    blue = (0...WIDTH).to_a.product((0...HEIGHT).to_a).select { |x, y| pixel(x, y) == 0x0000ff }
    columns, rows = blue.transpose.map(&:uniq)
    [columns.min, rows.min, columns.size, rows.size]
  end

  data("larger" => 40, "smaller" => 10)
  test "an image with an offset stays in its place when the size of the fonts changes" do |size|
    width = @fonts.cell_width
    height = @fonts.cell_height
    offset_x = width / 2
    offset_y = height / 3
    @terminal.feed("\e[2;3H")
    @terminal.place_image(solid(0, 0, 255), width: width * 2, height:, offset_x:, offset_y:)
    draw
    assert_equal [(width * 2) + offset_x, height + offset_y, width * 2, height], blue_area
    with_fonts(size:) do
      @terminal.set_cell_size(@fonts.cell_width, @fonts.cell_height)
      draw
      expected = [(2 + offset_x.fdiv(width)) * @fonts.cell_width, (1 + offset_y.fdiv(height)) * @fonts.cell_height,
                  @fonts.cell_width * 2, @fonts.cell_height]
      expected.zip(blue_area) { |length, drawn| assert_in_delta length, drawn, 1 }
    end
  end

  data([13, 20, 27, 31].to_h { |size| ["size #{size}", size] })
  test "an image with an offset keeps its pixels" do |size|
    colors = ->(x, y) { [x * 16, y * 16, (x + y).odd? ? 255 : 0] }
    image = picture(16, 16, channels: 3, &colors)
    expected = (0...16).to_a.product((0...16).to_a).map { |x, y| Obentou::Color.rgb(*colors.call(x, y)) }
    with_fonts(size:) do
      @terminal.set_cell_size(@fonts.cell_width, @fonts.cell_height)
      (0...@fonts.cell_height).each do |offset_y|
        offset_x = offset_y % @fonts.cell_width
        @terminal.feed("\e[2J\e[2;4H")
        @terminal.place_image(image, width: 16, height: 16, offset_x:, offset_y:)
        draw
        left = (@fonts.cell_width * 3) + offset_x
        top = @fonts.cell_height + offset_y
        drawn = (0...16).to_a.product((0...16).to_a).map { |x, y| pixel(left + x, top + y) }
        assert_equal expected, drawn, "offset #{offset_x}, #{offset_y}"
      end
    end
  end

  test "images stay inside the grid" do
    padding = 10
    right = padding + (20 * @fonts.cell_width)
    bottom = padding + (5 * @fonts.cell_height)
    background = @terminal.palette.background
    @terminal.place_image(solid(0, 0, 255), width: WIDTH, height: HEIGHT, move: :stay)
    @terminal.feed("\e[5;1H\n")
    draw(padding:)
    assert_equal [0x0000ff] * 2, [pixel(padding, padding), pixel(right - 1, bottom - 1)]
    assert_equal [background] * 4, [pixel(padding, padding - 1), pixel(padding - 1, padding), pixel(right, padding),
                                    pixel(padding, bottom)]
  end

  test "what is seen of an image does not change when the grid cuts the rest off" do
    padding = 4
    size = { width: (@fonts.cell_width * 20) + 50, height: (@fonts.cell_height * 6) + 10, move: :stay }
    @terminal.place_image(stripes, **size)
    @terminal.feed("\e[5;1H\n")
    draw(padding:)
    visible = pixels_of_grid(padding, padding)
    # A larger grid shows all of it, two rows further down.
    @terminal = Obentou::Terminal.new(cols: 26, rows: 8)
    @terminal.set_cell_size(@fonts.cell_width, @fonts.cell_height)
    @terminal.feed("\e[?25l\e[2;1H")
    @terminal.place_image(stripes, **size)
    draw
    assert_operator visible.uniq.size, :>, 1000
    pairs = visible.flatten.zip(pixels_of_grid(0, @fonts.cell_height * 2).flatten)
    assert_operator pairs.map { |cut, whole| (cut - whole).abs }.max, :<=, 1, "the image has moved or changed its scale"
  end

  # The channels of the pixels of 20 columns and 5 rows.
  def pixels_of_grid(left, top)
    (0...(@fonts.cell_height * 5)).to_a.product((0...(@fonts.cell_width * 20)).to_a).map do |y, x|
      @image.pixels.byteslice((((top + y) * WIDTH) + left + x) * 4, 3).bytes
    end
  end

  test "only images are cut off at the grid" do
    @terminal.place_image(solid(0, 0, 255), width: 10, height: 10, z: 1)
    draw(padding: 10)
    @terminal.palette.background = 0x123456
    draw(padding: 10)
    assert_equal [0x123456] * 2, [pixel(0, 0), pixel(WIDTH - 1, HEIGHT - 1)]
  end

  data("lowest above" => [-1_073_741_824, 0x0000ff], "highest below" => [-1_073_741_825, 0x00ff00])
  test "draws images with a very low z under the background of cells" do |(z, expected)|
    @terminal.feed("\e[48;2;0;255;0m \e[0m\e[H")
    size = { width: @fonts.cell_width * 2, height: @fonts.cell_height }
    @terminal.place_image(solid(0, 0, 255), **size, z:, move: :stay)
    draw
    assert_equal [expected, 0x0000ff], [cell(0, 0), cell(1, 0)]
  end

  # Places images of one color, without an id where it is nil. Each has another size, since it would replace the last.
  def stack(ids)
    ids.each_with_index.map do |id, index|
      color = [index + 1, 0, id.to_i]
      image = solid(*color)
      image.id = id
      @terminal.place_image(image, width: @fonts.cell_width * (index + 1), height: 40, move: :stay)
      Obentou::Color.rgb(*color)
    end
  end

  data("ids" => [[2, 1], 0], "same id" => [[1, 1], 1], "between ids" => [[9, nil, 5], 0],
       "after ids" => [[9, 5, nil], 2], "no ids" => [[nil, nil], 1])
  test "of images with the same z, the one with the highest id is on top" do |(ids, top)|
    colors = stack(ids)
    draw
    assert_equal colors[top], pixel(1, 1)
  end

  def animation(plays:)
    frames = [["\xFF\x00\x00".b, 100], ["\x00\xFF\x00".b, 100]].map do |pixels, delay|
      Obentou::Graphics::Frame.new(pixels:, delay:)
    end
    Obentou::Graphics::Image.new(width: 1, height: 1, channels: 3, frames:, plays:)
  end

  test "an animation goes on while its image is out of view" do
    @terminal.place_image(animation(plays: 1), width: 40, height: 40)
    draw(time: 1000)
    assert_equal 0xff0000, cell(0, 0)
    @terminal.feed("\e[5;1H#{"\n" * 10}")
    draw(time: 1050)
    assert_equal @terminal.palette.background, cell(0, 0)
    @terminal.screen.scroll_viewport(100)
    draw(time: 5000)
    assert_equal 0x00ff00, cell(0, 0)
    assert_nil self.class.renderer.next_frame_in
  end
end

# Themes, and how well text can be read in them.
module ReadabilityHelpers
  THEMES = { "light" => :light, "dark" => :obentou }.freeze

  def use_theme(name) = @terminal.palette.apply(Obentou::Theme.fetch(name))

  # From 1 (the same) to 21 (black on white), as in WCAG 2.
  def contrast(one, other)
    low, high = [one, other].map do |color|
      [[16, 0.2126], [8, 0.7152], [0, 0.0722]].sum do |shift, weight|
        weight * ((((color >> shift) & 0xFF) / 255.0)**2.2)
      end
    end.minmax
    (high + 0.05) / (low + 0.05)
  end

  # How clear the text of a cell is on the color of the corner of the cell.
  def clearness(col, row)
    colors = cell_colors(col, row)
    colors.uniq.map { |color| contrast(color, colors.first) }.max
  end
end

class RendererSelectionTest < Test::Unit::TestCase
  include RendererHelpers
  include ReadabilityHelpers

  data(THEMES)
  test "selected inverse text is readable" do |theme|
    use_theme(theme)
    @terminal.feed("\e[7mW弁\e[0m")
    draw(selection: [[0, 0, 3]])
    [0, 1].each do |col|
      assert_equal @terminal.palette.selection, cell_colors(col, 0).first
      assert_operator clearness(col, 0), :>=, 3, "column #{col}"
    end
  end

  test "selected inverse text is darker than the selection in the light theme" do
    use_theme(:light)
    @terminal.feed("\e[7m█\e[0m")
    draw(selection: [[0, 0, 1]])
    assert_equal @terminal.palette.foreground, cell(0, 0)
  end

  data("plain in light" => [:light, "39"], "plain in dark" => [:obentou, "39"], "colored" => [:obentou, "31"],
       "bold" => [:light, "1;34"], "lines" => [:light, "4;9;58:5:1"])
  test "selected text that is readable keeps its pixels" do |(theme, params)|
    use_theme(theme)
    text = "\e[H\e[#{params}mWa => 弁\e[0m"
    red, green, blue = @terminal.palette.selection.digits(256).reverse
    @terminal.feed("\e[48;2;#{red};#{green};#{blue}m#{text.delete_suffix("\e[0m")}\e[0m")
    draw
    expected = @image.pixels
    @terminal.feed(text)
    draw(selection: [[0, 0, 8]])
    assert_true expected == @image.pixels, "the text has changed"
  end

  test "a match on selected text looks like any other match" do
    use_theme(:obentou)
    @terminal.feed("\e[7mabc\e[0m")
    highlights = [[0, 1, 1, :current]]
    draw(highlights:)
    expected = cell_colors(1, 0)
    draw(highlights:, selection: [[0, 0, 3]])
    assert_equal expected, cell_colors(1, 0)
    assert_operator clearness(0, 0), :>=, 3
  end

  test "selected text of the history is readable" do
    use_theme(:light)
    @terminal.feed("\e[7m█\e[0m#{"\r\n" * 7}")
    @terminal.screen.scroll_viewport(100)
    draw(selection: [[0, 0, 20]])
    assert_equal [@terminal.palette.foreground, @terminal.palette.selection], [cell(0, 0), cell(1, 0)]
  end

  test "selected text that is secret stays so" do
    @terminal.feed("\e[8;7mW")
    draw(selection: [[0, 0, 1]])
    assert_equal [@terminal.palette.selection], cell_colors(0, 0).uniq
  end

  test "a selection does not build rows again, nor add calls for text" do
    @terminal.feed("\e[7m#{"a" * 100}")
    count = draw_calls
    rows = @terminal.screen.lines.map(&:cache)
    assert_equal count + 1, draw_calls(selection: (0...5).map { |row| [row, 0, 20] })
    assert_true(rows.zip(@terminal.screen.lines).all? { |row, line| row.equal?(line.cache) })
  end
end

class RendererOverlayTest < Test::Unit::TestCase
  include RendererHelpers
  include ReadabilityHelpers

  PADDING = 8

  def background = @terminal.palette.background

  data(THEMES)
  test "highlights matches, and the current one more" do |theme|
    use_theme(theme)
    draw(highlights: [[1, 2, 3, :match], [2, 0, 2, :current]])
    match = cell(2, 1)
    current = cell(0, 2)
    assert_equal [background, match, match, background], [cell(1, 1), cell(3, 1), cell(4, 1), cell(5, 1)]
    assert_equal [current, background], [cell(1, 2), cell(2, 2)]
    assert_equal 4, [background, match, current, @terminal.palette.selection].uniq.size
    assert_operator contrast(current, background), :>, contrast(match, background)
  end

  data("light" => [:light, ""], "dark" => [:obentou, ""], "inverse in light" => [:light, "7"],
       "inverse in dark" => [:obentou, "7"], "yellow" => [:light, "38;2;255;226;122"], "faint" => [:obentou, "2"],
       "orange" => [:obentou, "38;2;255;160;51"], "colored" => [:obentou, "30;44"])
  test "highlighted text is readable, whatever its colors are" do |(theme, params)|
    use_theme(theme)
    @terminal.feed("\e[#{params}mW弁")
    %i[match current].each do |kind|
      draw(highlights: [[0, 0, 3, kind]])
      [0, 1].each { |col| assert_operator clearness(col, 0), :>=, 3, "#{kind} #{col}" }
    end
  end

  test "highlights keep the colors of text that is readable on them" do
    use_theme(:light)
    @terminal.feed("\e[38;2;0;0;160m█")
    draw(highlights: [[0, 0, 1, :match]])
    assert_equal 0x0000a0, cell(0, 0)
  end

  data("whole" => [0, 5], "from a second half" => [1, 4], "one half of each" => [1, 2], "with a blank" => [3, 2],
       "up to a first half" => [0, 3])
  test "decorated wide characters are whole in a match" do |(column, count)|
    use_theme(:light)
    last = column + count == 5 ? 5 : 4
    first = column == 3 ? 2 : 0
    # The same text in the colors of the match, and no match.
    colors = [Obentou::Gpu::Overlay::DARK_TEXT, Obentou::Gpu::Overlay::HIGHLIGHTS[:light][:match]]
    foreground, background = colors.map { |color| color.digits(256).reverse.join(";") }
    @terminal.feed("\e[4;9;38;2;#{foreground};48;2;#{background}m弁当 ")
    draw
    expected = (first...last).map { |col| cell_colors(col, 0) }
    @terminal.feed("\e[H\e[0;4;9;7m弁当 ")
    draw(highlights: [[0, column, count, :match]])
    (first...last).zip(expected) { |col, colors| assert_true colors == cell_colors(col, 0), "column #{col}" }
  end

  test "highlighted text that is secret stays so" do
    @terminal.feed("\e[8;7mW")
    draw(highlights: [[0, 0, 1, :current]])
    assert_equal 1, cell_colors(0, 0).uniq.size
  end

  test "highlights belong to the visible rows" do
    @terminal.feed("\e[7m \e[0m#{"\r\n" * 7}")
    @terminal.screen.scroll_viewport(100)
    draw(highlights: [[0, 0, 1, :match]])
    assert_not_equal background, cell(0, 0)
    assert_not_equal @terminal.palette.foreground, cell(0, 0)
  end

  data(THEMES)
  test "a hint is clear on top of the text" do |theme|
    use_theme(theme)
    @terminal.feed("███\r\n███")
    draw(labels: [[0, 1, "a", :hint]])
    assert_equal @terminal.palette.foreground, cell(0, 0)
    assert_equal @terminal.palette.foreground, cell(2, 0)
    assert_equal @terminal.palette.foreground, cell(1, 1)
    corner = cell_colors(1, 0).first
    assert_operator contrast(corner, 0x000000), :>, 9
    assert_operator clearness(1, 0), :>=, 7
  end

  data(THEMES)
  test "a note is faint text on the background" do |theme|
    use_theme(theme)
    @terminal.feed("███W")
    draw(labels: [[0, 1, "W", :note]])
    assert_equal background, cell_colors(1, 0).first
    assert_operator clearness(1, 0), :<, clearness(3, 0)
    assert_operator clearness(1, 0), :>=, 2.5
  end

  test "labels are cut off at the right edge" do
    draw(labels: [[0, 18, "弁当", :hint], [1, 19, "弁", :hint], [2, 25, "a", :hint], [9, 0, "a", :hint]])
    label = cell_colors(18, 0).first
    assert_not_equal background, label
    edge = 20 * @fonts.cell_width
    assert_equal([[background] * 5] * 2, [0, 1].map { |row| Array.new(5) { |x| pixel(edge + x, (row * 24) + 5) } })
    assert_equal [background], cell_colors(19, 1).uniq
    assert_equal [background], cell_colors(0, 4).uniq
  end

  test "labels show broken text and control characters without harm" do
    assert_nothing_raised { draw(labels: [[0, 0, "a\xFF\n\tb", :note]], bar: ["\xFF\e[31m", 2]) }
  end

  # The colors of a row of the grid, from the left edge of the window to the right one.
  def line_of_window(row, y = 0)
    (0...WIDTH).map { |x| pixel(x, PADDING + (row * @fonts.cell_height) + y) }
  end

  data(THEMES)
  test "the bar covers the last row across the window" do |theme|
    use_theme(theme)
    @terminal.feed("\e[5;1H#{"█" * 20}")
    draw(bar: ["find", nil], padding: PADDING)
    colors = line_of_window(4).uniq
    assert_equal 1, colors.size
    assert_operator contrast(colors.first, background), :>, 5
    assert_equal [background], line_of_window(3, @fonts.cell_height - 1).uniq
    assert_operator (0...HEIGHT).map { |y| pixel(PADDING + (@fonts.cell_width / 2), y) }.uniq.size, :>, 1
  end

  test "the bar has a cursor" do
    draw(bar: ["ab", 1])
    with_cursor = @image.pixels
    x = @fonts.cell_width
    y = 4 * @fonts.cell_height
    cursor = pixel(x, y)
    assert_not_equal pixel(x - 1, y), cursor
    assert_equal cursor, pixel(x, y + @fonts.cell_height - 1)
    draw(bar: ["ab", nil])
    assert_false with_cursor == @image.pixels
    assert_not_equal cursor, pixel(x, y)
  end

  data("no cursor" => ["#{"x" * 30}#{"ab" * 10}", nil, "ab" * 10, nil],
       "cursor at the end" => ["#{"x" * 30}#{"ab" * 9}c", 49, "#{"ab" * 9}c", 19],
       "cursor at the start" => ["cd#{"ab" * 20}", 0, "cd#{"ab" * 9}", 0],
       "cursor in the middle" => ["#{"x" * 10}cd#{"ab" * 20}", 10, "cd#{"ab" * 9}", 0],
       "half of a wide character" => ["弁#{"x" * 18}", 20, " #{"x" * 18}", 19])
  test "the end of a long text in the bar is visible, or else its cursor" do |(text, column, visible, visible_column)|
    pictures = [[text, column], [visible, visible_column]].map do |bar|
      draw(bar:)
      @image.pixels
    end
    assert_true pictures[0] == pictures[1]
  end

  test "draws unfinished text at the cursor of the bar" do
    draw(bar: ["ab", 2])
    without = cell_colors(3, 4)
    empty = @image.pixels
    @terminal.feed("\e[?25h")
    draw(bar: ["ab", 2], preedit: "弁")
    assert_equal [background], cell_colors(0, 0).uniq, "it is at the cursor of the terminal"
    assert_false empty == @image.pixels
    assert_not_equal without, cell_colors(3, 4)
    draw(bar: ["x" * 40, 40], preedit: "弁")
    assert_operator cell_colors(19, 4).uniq.size, :>, 1
  end

  data(THEMES)
  test "marks rows in the padding" do |theme|
    use_theme(theme)
    draw(marks: [[0, :failed], [2, :succeeded], [9, :failed]], padding: PADDING)
    colors = [0, 1, 2].map { |row| line_of_window(row, @fonts.cell_height / 2).first(PADDING).uniq - [background] }
    assert_equal [[@terminal.palette[1]], [], [@terminal.palette[2]]], colors
    assert_equal background, pixel(PADDING, PADDING + (@fonts.cell_height / 2))
  end

  test "marks need padding" do
    draw
    empty = @image.pixels
    draw(marks: [[0, :failed]])
    assert_true empty == @image.pixels
  end

  data("normal" => [:normal, nil], "error" => [:error, 1], "paused" => [:paused, 3])
  test "shows the progress at the top of the window" do |(state, color)|
    draw(progress: [state, 50], padding: PADDING)
    color = color ? @terminal.palette[color] : @terminal.palette.cursor
    assert_equal [color] * 2, [pixel(0, 0), pixel((WIDTH / 2) - 1, 0)]
    assert_not_equal color, pixel((WIDTH / 2) + 1, 0)
    assert_equal background, pixel(0, PADDING - 1)
    assert_nil self.class.renderer.next_frame_in
  end

  test "progress without a number fills the line" do
    draw(progress: [:error, nil])
    assert_equal [@terminal.palette[1]], (0...WIDTH).map { |x| pixel(x, 0) }.uniq
  end

  test "the progress is visible with a cursor in the color of the window" do
    @terminal.palette.cursor = background
    draw(progress: [:normal, 50])
    assert_equal @terminal.palette[4], pixel(0, 0)
  end

  test "progress without an end moves, and asks for frames" do
    positions = [0, 250, 500, 1000, 1500].map do |time|
      draw(progress: [:indeterminate, nil], time:)
      assert_equal 33, self.class.renderer.next_frame_in
      moving = (0...WIDTH).select { |x| pixel(x, 0) == @terminal.palette.cursor }
      assert_in_delta WIDTH / 4, moving.size, 1
      moving.first
    end
    assert_equal positions.first(4).sort, positions.first(4)
    assert_equal [0, WIDTH * 3 / 4], positions.values_at(0, 3)
    assert_equal positions[2], positions[4]
    draw
    assert_nil self.class.renderer.next_frame_in
  end

  ALL = { highlights: [[0, 0, 2, :match], [0, 3, 2, :current]], labels: [[1, 0, "as", :hint], [1, 5, "2s", :note]],
          list: [["new tab", "t", :item], ["close", nil, :chosen]], status: "main", bar: ["find: x", 7],
          marks: [[0, :failed], [1, :succeeded]], progress: [:normal, 30] }.freeze

  test "overlays need one call, and no row is built again" do
    @terminal.feed("some text")
    count = draw_calls
    rows = @terminal.screen.lines.map(&:cache)
    more = ALL.merge(labels: ALL[:labels] * 5, marks: ALL[:marks] * 5, highlights: ALL[:highlights] * 5)
    assert_operator draw_calls(**more), :<=, count + 2
    assert_equal draw_calls(**ALL), draw_calls(**more)
    assert_true(rows.zip(@terminal.screen.lines).all? { |row, line| row.equal?(line.cache) })
    assert_equal count, draw_calls
    assert_equal 0, Obentou::Native::Gl.get_error
  end

  test "a list that changes builds no row again, and needs no more calls" do
    @terminal.feed("some text")
    count = draw_calls
    rows = @terminal.screen.lines.map(&:cache)
    [0, 1, 2].each do |chosen|
      list = Array.new(3 + chosen) { |index| ["entry #{index}", "note", index == chosen ? :chosen : :item] }
      assert_equal count + 1, draw_calls(list:, bar: ["find", 4], status: "at #{chosen}")
    end
    assert_true(rows.zip(@terminal.screen.lines).all? { |row, line| row.equal?(line.cache) })
    assert_equal count, draw_calls
  end

  data("labels" => { labels: [[2, 0, "stuv", :hint]] }, "bar" => { bar: ["stuv", 4] },
       "list" => { list: [["st", "uv", :item]] }, "status" => { status: "stuv" },
       "highlights" => { highlights: [[0, 0, 2, :current]] })
  test "makes room on the atlas for overlays" do |overlay|
    @terminal.feed("ab")
    draw(**overlay)
    expected = @image.pixels
    with_small_atlas do
      older = "ABCDEFGHIJKLMNOP"
      (0..older.length).each do |count|
        @fonts.start_over
        older[0, count].each_char { |char| @fonts.glyphs(char.ord, 0) }
        draw(**overlay)
        assert_true expected == @image.pixels, "garbled after #{count} older glyphs"
      end
    end
  end

  data("list" => ->(text) { { list: [[text, nil, :item]] } }, "status" => ->(text) { { status: text } })
  test "is complete again when a row of the window that did not fit on the atlas changes" do |row|
    @terminal.feed("abcdefgh")
    draw(**row.call("xyz"))
    expected = @image.pixels
    with_small_atlas do
      draw(**row.call("ABCDEFGHIJKLMNOPQRST"))
      assert_true @fonts.full?
      draw(**row.call("xyz"))
      assert_true expected == @image.pixels, "it kept its missing glyphs"
    end
  end

  test "makes room on a crowded atlas for selected text only when it is drawn again" do
    letters = RendererTest::LETTERS
    with_small_atlas do
      [["\e[0m", 0], ["\e[7m", 1]].each do |params, times|
        @terminal.feed("\e[H#{params}#{letters}")
        draw
        generation = @fonts.generation
        2.times { draw(selection: [[0, 0, 20]]) }
        assert_equal generation + times, @fonts.generation, params.inspect
      end
    end
  end

  # A ligature has other glyphs than its characters, which are drawn when a part is selected.
  test "makes room on the atlas for a selected part of a ligature" do
    fonts = @fonts
    with_small_atlas do
      @fonts.define_singleton_method(:ligatures?) { true }
      @fonts.define_singleton_method(:ligature) { |*| glyphs("x".ord, 0) }
      @terminal.feed("\e[7m=>")
      draw(selection: [[0, 0, 1]])
      expected = @image.pixels
      older = "ABCDEFGHIJKLMNOP"
      (0..older.length).each do |count|
        @fonts.start_over
        older[0, count].each_char { |char| @fonts.glyphs(char.ord, 0) }
        draw(selection: [[0, 0, 1]])
        assert_true expected == @image.pixels, "garbled after #{count} older glyphs"
      end
    end
  ensure
    @fonts = fonts
  end

  test "starts over once when the overlays do not fit on the atlas" do
    with_small_atlas do
      @terminal.feed("ab")
      bar = [[*"a".."z", *"A".."Z"].join, 0]
      labels = [[0, 0, [*"0".."9", *"À".."Ö"].join, :hint]]
      generation = @fonts.generation
      [0, 40, 80].each { |time| draw(bar:, labels:, progress: [:indeterminate, nil], time:) }
      assert_equal generation + 1, @fonts.generation
    end
  end
end

# The rows across the window: the list, the bar and the status.
class RendererRowsTest < Test::Unit::TestCase
  include RendererHelpers
  include ReadabilityHelpers

  PADDING = 8
  LIST = [["add", "xy", :item], ["old", "xy", :chosen]].freeze

  def background = @terminal.palette.background

  def draw(**) = super(padding: PADDING, **)

  # Cells are inside the padding.
  def pixel(x, y) = super(x + PADDING, y + PADDING)

  # The pixels of a row that touch no text, from the left edge of the window to the right one.
  def edge(row, y = 0) = (-PADDING...(WIDTH - PADDING)).map { |x| pixel(x, (row * @fonts.cell_height) + y) }.uniq

  def written(row) = (0...20).select { |col| cell_colors(col, row).uniq.size > 1 }

  # The pixels from one row of the grid to another.
  def rows_of_pixels(rows)
    stride = WIDTH * 4 * @fonts.cell_height
    @image.pixels.byteslice((PADDING * WIDTH * 4) + (rows.begin * stride), rows.size * stride)
  end

  data(THEMES)
  test "a list lies directly above the bar, across the window" do |theme|
    use_theme(theme)
    @terminal.feed("█" * 100)
    draw(bar: ["find", nil])
    grid = rows_of_pixels(0...2)
    bar = rows_of_pixels(4...5)
    draw(list: LIST, bar: ["find", nil])
    item, chosen, bar_color = [2, 3, 4].map { |row| edge(row) }
    assert_equal [1, 1, 1], [item, chosen, bar_color].map(&:size)
    assert_equal 4, [background, *item, *chosen, *bar_color].uniq.size
    assert_equal([item, chosen], [2, 3].map { |row| edge(row, @fonts.cell_height - 1) })
    assert_true grid == rows_of_pixels(0...2), "the list covers more than its rows"
    assert_true bar == rows_of_pixels(4...5), "the list changes the bar"
  end

  test "a list without a bar ends at the bottom of the grid" do
    draw(list: LIST)
    assert_equal([[background]] * 3, [0, 1, 2].map { |row| edge(row) })
    assert_equal 3, [[background], edge(3), edge(4)].uniq.size
    assert_equal [background], edge(5)
  end

  test "a list that is too long is cut at the top of the grid" do
    draw(list: ([["a", nil, :chosen]] * 9) + LIST)
    assert_equal [background], (0...WIDTH).map { |x| pixel(x - PADDING, -1) }.uniq
    assert_equal [edge(4), edge(3)], [edge(0), edge(3)]
    assert_equal [0, 1, 2, 18, 19], written(4)
  end

  test "the note is at the right" do
    draw(list: LIST)
    assert_equal [[0, 1, 2, 18, 19]] * 2, [written(3), written(4)]
  end

  data("before a note" => ["m" * 40, "xy", "#{"m" * 16}…", "xy"],
       "without a note" => ["m" * 40, nil, "#{"m" * 19}…", nil],
       "a wide character" => ["弁" * 12, "xy", "#{"弁" * 8}…", "xy"])
  test "a long text of a list is cut" do |(text, note, visible, visible_note)|
    pictures = [[text, note], [visible, visible_note]].map do |entry|
      draw(list: [[*entry, :item]])
      @image.pixels
    end
    assert_true pictures[0] == pictures[1]
    assert_equal note ? [18, 19] : [17, 18, 19], written(4).last(note ? 2 : 3)
    assert_not_include written(4), 17 if note
  end

  data(THEMES)
  test "a list and the status are legible" do |theme|
    use_theme(theme)
    draw(list: [["W弁", "W", :item], ["W弁", "W", :chosen]], status: "W弁")
    [3, 4, 5].each { |row| assert_operator clearness(0, row), :>=, 3, "row #{row}" }
    [3, 4].each do |row|
      assert_operator clearness(19, row), :>=, 2.5, "note in row #{row}"
      assert_operator clearness(19, row), :<, clearness(0, row)
    end
  end

  data(THEMES)
  test "the status is a calm row below the grid" do |theme|
    use_theme(theme)
    @terminal.feed("some text\e[5;1Hlast")
    bar = { bar: ["find", 4] }
    [{}, bar].each do |view|
      draw(**view)
      grid = rows_of_pixels(0...5)
      draw(**view, status: "")
      assert_equal 1, edge(5).size
      assert_empty written(5)
      draw(**view, status: "main")
      assert_true grid == rows_of_pixels(0...5), "the status changes the grid"
      assert_equal [0, 1, 2, 3], written(5)
      assert_equal [background], edge(6)
    end
    status, bar = [5, 4].map { |row| edge(row).first }
    assert_equal 3, [background, status, bar].uniq.size
    assert_operator contrast(status, background), :<, contrast(bar, background)
  end

  test "the beginning of a long status is visible" do
    pictures = ["ab#{"m" * 40}", "ab#{"m" * 17}…"].map do |status|
      draw(status:)
      @image.pixels
    end
    assert_true pictures[0] == pictures[1]
  end
end
