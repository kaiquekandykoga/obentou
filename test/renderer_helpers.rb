# frozen_string_literal: true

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
