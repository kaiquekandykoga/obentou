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

  test "reports no OpenGL errors" do
    @terminal.feed("text \e[4:3mcurly\e[0m 弁当 🍱 == =>")
    draw(cursor: true, preedit: "べ")
    assert_equal 0, Obentou::Native::Gl.get_error
  end
end
