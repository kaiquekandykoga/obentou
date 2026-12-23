# frozen_string_literal: true

require "test_helper"

class OverlayTest < Test::Unit::TestCase
  Quad = Data.define(:x, :y, :width, :height, :u, :v, :uw, :vh, :color, :mode)

  COLS = 10
  WIDTH = 10
  HEIGHT = 20

  # Draws every character as a 5x5 glyph whose atlas column is its codepoint.
  class FakeFonts
    attr_reader :requests

    def initialize = @requests = []

    def cell_width = WIDTH
    def cell_height = HEIGHT
    def underline_y = 17
    def strike_y = 7
    def line_thickness = 1
    def ligatures? = false

    def glyphs(char, _variant)
      @requests << char
      [Obentou::Font::Glyph.new(x: 1, y: 2, width: 5, height: 5, u: char.ord, v: 0, color: char.ord >= 0x1F000)]
    end
  end

  setup do
    @fonts = FakeFonts.new
    @palette = Obentou::Palette.new
    @builder = Obentou::Gpu::RowBuilder.new(@fonts, @palette)
    @overlay = Obentou::Gpu::Overlay.new(@fonts, @palette, @builder)
    @terminal = Obentou::Terminal.new(cols: COLS, rows: 3, palette: @palette)
  end

  def use_theme(name) = @palette.apply(Obentou::Theme.fetch(name))

  def selected_text(selection, **)
    view = Obentou::Gpu::View.new(width: 100, height: 60, selection:, **)
    @overlay.selected_text(@terminal.screen.visible_lines, view)
  end

  def quads(pieces)
    pieces.flat_map do |y, data|
      data.unpack(Obentou::Gpu::RowBuilder::FORMAT * (data.bytesize / 24)).each_slice(10).map do |values|
        Quad.new(*values).then { |quad| quad.with(y: quad.y + y) }
      end
    end
  end

  # The characters that are drawn again: [row, column, character, color].
  def drawn_again(selection, **)
    glyphs = quads(selected_text(selection, **)).reject { |quad| quad.uw.zero? }
    glyphs.map { |quad| [quad.y / HEIGHT, quad.x / WIDTH, quad.u.chr(Encoding::UTF_8), quad.color >> 8] }
  end

  data("inverse in light" => [:light, "7"], "white in light" => [:light, "37"],
       "bright white in light" => [:light, "97"], "faint yellow in light" => [:light, "2;33"],
       "inverse in dark" => [:obentou, "7"], "gray in dark" => [:obentou, "90"], "black in dark" => [:obentou, "30"],
       "direct" => [:light, "38;2;216;211;234"])
  test "selected text that cannot be read is drawn in the color of plain text" do |(theme, params)|
    use_theme(theme)
    @terminal.feed("\e[#{params}mab")
    foreground = @palette.foreground
    assert_equal [[0, 0, "a", foreground], [0, 1, "b", foreground]], drawn_again([[0, 0, 2]])
  end

  data("plain in light" => [:light, "0"], "faint in light" => [:light, "2"], "yellow in light" => [:light, "33"],
       "plain in dark" => [:obentou, "0"], "faint in dark" => [:obentou, "2"], "red in dark" => [:obentou, "31"],
       "blue in dark" => [:obentou, "34"])
  test "selected text that can be read is not drawn again" do |(theme, params)|
    use_theme(theme)
    @terminal.feed("\e[#{params}mab")
    assert_empty selected_text([[0, 0, COLS]])
  end

  data("dark" => [0x202020, 0x303030, 0xffffff], "light" => [0xe0e0e0, 0xd0d0d0, 0x1b1a1f])
  test "text is dark or light when plain text cannot be read on the selection" do |(selection, foreground, expected)|
    @palette.selection = selection
    @palette.foreground = foreground
    @terminal.feed("a")
    assert_equal [[0, 0, "a", expected]], drawn_again([[0, 0, 1]])
  end

  test "decides again when a program changes the colors" do
    @terminal.feed("\e[31ma")
    assert_empty drawn_again([[0, 0, 1]])
    @palette[1] = @palette.selection
    assert_equal [[0, 0, "a", @palette.foreground]], drawn_again([[0, 0, 1]])
    @palette.selection = 0x000000
    assert_empty drawn_again([[0, 0, 1]])
  end

  test "only what is selected is drawn again, on the color of the selection" do
    @terminal.feed("\e[7mabcd\r\nefgh")
    selection = [[0, 1, 2], [1, 3, 1]]
    assert_equal([[0, 1, "b"], [0, 2, "c"], [1, 3, "h"]], drawn_again(selection).map { |cell| cell.first(3) })
    backgrounds = quads(selected_text(selection)).select { |quad| quad.uw.zero? }
    assert_equal([[10, 0, WIDTH * 2, HEIGHT], [30, HEIGHT, WIDTH, HEIGHT]],
                 backgrounds.map { |quad| [quad.x, quad.y, quad.width, quad.height] })
    assert_equal([@palette.selection], backgrounds.map { |quad| quad.color >> 8 }.uniq)
  end

  test "wide characters are drawn whole" do
    @terminal.feed("\e[7m弁\e[0ma")
    background, glyph, = quads(selected_text([[0, 0, 3]]))
    assert_equal [0, WIDTH * 2], [background.x, background.width]
    assert_equal ["弁".ord, @palette.foreground], [glyph.u, glyph.color >> 8]
  end

  test "color emoji keep their colors" do
    @terminal.feed("\e[7m🍱\e[0;2;37m🍱")
    colors = quads(selected_text([[0, 0, 4]])).reject { |quad| quad.uw.zero? }.map(&:color)
    row = quads([[0, @builder.build(@terminal.screen.lines[0]).glyphs]]).map(&:color)
    assert_equal row, colors
  end

  test "lines under and through the text get its color" do
    @terminal.feed("\e[7;4;9;58:5:1m \e[0m")
    lines = quads(selected_text([[0, 0, 1]])).select { |quad| quad.height == 1 }
    assert_equal([[17, @palette.foreground], [7, @palette.foreground]], lines.map { |quad| [quad.y, quad.color >> 8] })
  end

  test "secret text, blanks and second halves cost nothing" do
    @terminal.feed("\e[7;8mab\e[0;7m  \e[0;8;9;7mc")
    assert_empty selected_text([[0, 0, COLS]])
    @terminal.feed("\e[2;1H\e[0;7m弁")
    @fonts.requests.clear
    assert_equal 1, selected_text([[1, 0, COLS]]).size
    assert_equal ["弁".ord], @fonts.requests
  end

  test "a selection may leave the lines and the screen" do
    @terminal.feed("\e[7m#{"a" * COLS}")
    selection = [[-1, 0, 2], [0, -2, 3], [0, COLS - 1, 5], [0, COLS + 2, 4], [3, 0, 2]]
    assert_equal([[0, 0], [0, COLS - 1]], drawn_again(selection).map { |cell| cell.first(2) })
  end

  test "a selection belongs to the visible rows" do
    @terminal.feed("\e[7mold\e[0m#{"\r\n" * 5}")
    assert_empty selected_text([[0, 0, 3]])
    @terminal.screen.scroll_viewport(100)
    assert_equal(%w[o l d], drawn_again([[0, 0, 3]]).map { |cell| cell[2] })
  end

  test "leaves the cells of a match to the match" do
    @terminal.feed("\e[7mabcde\r\nabcde")
    highlights = [[0, 1, 2, :match], [0, 4, 9, :current]]
    drawn = drawn_again([[0, 0, 5], [1, 0, 2]], highlights:)
    assert_equal([[0, 0], [0, 3], [1, 0], [1, 1]], drawn.map { |cell| cell.first(2) })
  end

  test "asks for the colors of a style once" do
    @terminal.feed("\e[7m#{"a" * COLS}\r\n#{"b" * COLS}")
    count = 0
    original = @builder.method(:colors)
    @builder.define_singleton_method(:colors) { |style| original.call(style).tap { count += 1 } }
    selected_text([[0, 0, COLS], [1, 0, COLS]])
    assert_equal 1, count
  end

  test "without a selection there is nothing to do" do
    @terminal.feed("\e[7mabc")
    assert_empty selected_text([])
    assert_empty @fonts.requests
  end
end
