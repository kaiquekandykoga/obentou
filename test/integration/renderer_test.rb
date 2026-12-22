# frozen_string_literal: true

require "test_helper"

# Draws in a window that is never shown and looks at the pixels.
class RendererTest < Test::Unit::TestCase
  WIDTH = 400
  HEIGHT = 200

  class << self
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

  setup do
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

  # Uses an atlas with room for only a few glyphs.
  def with_small_atlas(size: 20, atlas_size: 64)
    fonts = @fonts
    @fonts = Obentou::Font::Collection.new(size:, atlas_size:)
    yield
  ensure
    @fonts.close
    @fonts = fonts
    @fonts.start_over # The small atlas has replaced its glyphs on the texture.
  end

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

  test "reports no OpenGL errors" do
    @terminal.feed("text \e[4:3mcurly\e[0m 弁当 🍱 == =>")
    draw(cursor: true, preedit: "べ")
    assert_equal 0, Obentou::Native::Gl.get_error
  end
end
