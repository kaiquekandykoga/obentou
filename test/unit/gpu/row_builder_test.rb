# frozen_string_literal: true

require "test_helper"

class RowBuilderTest < Test::Unit::TestCase
  Style = Obentou::Style
  Quad = Data.define(:x, :y, :width, :height, :u, :v, :uw, :vh, :color, :mode)

  # Draws every character as a 5x5 glyph whose atlas column is its codepoint.
  class FakeFonts
    attr_reader :requests

    def initialize = @requests = []
    def cell_width = 10
    def cell_height = 20
    def underline_y = 17
    def line_thickness = 1
    def ligatures? = true

    def glyphs(char, variant)
      @requests << [char, variant]
      code = char.is_a?(String) ? char.ord : char
      [glyph(code)]
    end

    def ligature(text, _variant) = text == "=>" ? [glyph(999)] : nil
    def sprite(name) = glyph({ curly: 1, dotted: 2, dashed: 3 }.fetch(name))

    def glyph(u) = Obentou::Font::Glyph.new(x: 1, y: 2, width: 5, height: 5, u:, v: 0, color: false)
  end

  setup do
    @fonts = FakeFonts.new
    @palette = Obentou::Palette.new
    @builder = Obentou::Gpu::RowBuilder.new(@fonts, @palette)
  end

  def build(text, params = "")
    terminal = Obentou::Terminal.new(cols: 10, rows: 1, palette: @palette)
    terminal.feed("\e[#{params}m#{text}")
    @row = @builder.build(terminal.screen.lines[0])
  end

  def quads(data)
    data.unpack(Obentou::Gpu::RowBuilder::FORMAT * (data.bytesize / 24))
        .each_slice(10).map { |values| Quad.new(*values) }
  end

  def rgba(color) = (color << 8) | 0xFF

  test "a blank row has no geometry" do
    row = build("")
    assert_empty row.backgrounds
    assert_empty row.glyphs
  end

  test "places glyphs relative to their cells" do
    build("a b")
    glyphs = quads(@row.glyphs)
    assert_equal([[1, 97], [21, 98]], glyphs.map { |quad| [quad.x, quad.u] })
    assert_equal rgba(@palette.foreground), glyphs[0].color
  end

  test "merges neighbours with the same background" do
    build("ab\e[42mc", "41")
    backgrounds = quads(@row.backgrounds)
    assert_equal([[0, 20, rgba(@palette[1])], [20, 10, rgba(@palette[2])]],
                 backgrounds.map { |quad| [quad.x, quad.width, quad.color] })
  end

  test "inverse swaps the colors" do
    build("a", "7;31")
    assert_equal rgba(@palette[1]), quads(@row.backgrounds)[0].color
    assert_equal rgba(@palette.background), quads(@row.glyphs)[0].color
  end

  test "chooses the font variant from the style" do
    build("a\e[3mb\e[0;3mc", "1")
    assert_equal [[97, 1], [98, 3], [99, 2]], @fonts.requests
  end

  test "hidden text has no glyphs and faint text is dimmed" do
    assert_empty build("a", "8").glyphs
    faint = quads(build("a", "2").glyphs)[0].color
    assert_not_equal rgba(@palette.foreground), faint
  end

  test "marks blinking text for the shader" do
    assert_true quads(build("a", "5").glyphs)[0].mode.anybits?(Obentou::Gpu::RowBuilder::BLINK)
  end

  test "draws underlines, strikes and overlines" do
    build("ab", "4;58:5:1")
    line = quads(@row.glyphs).last
    assert_equal [0, 17, 20, 1, rgba(@palette[1])], [line.x, line.y, line.width, line.height, line.color]
    assert_equal(2, quads(build("a", "21").glyphs).count { |quad| quad.mode.zero? })
    assert_equal(2, quads(build("ab", "4:3").glyphs).count { |quad| quad.u == 1 })
    assert_equal(2, quads(build("a", "9;53").glyphs).count { |quad| quad.mode.zero? })
  end

  test "underlines spaces too" do
    assert_equal 30, quads(build("a b", "4").glyphs).last.width
  end

  test "replaces ligatures" do
    assert_equal [97, 999, 98], quads(build("a=>b").glyphs).map(&:u)
    assert_equal [97, "=".ord, "=".ord], quads(build("a==").glyphs).map(&:u)
  end

  test "draws a wide character once" do
    build("弁x")
    assert_equal [1, 21], quads(@row.glyphs).map(&:x)
  end
end
