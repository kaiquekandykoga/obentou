# frozen_string_literal: true

require "test_helper"

class RowBuilderTest < Test::Unit::TestCase
  Style = Obentou::Style
  Quad = Data.define(:x, :y, :width, :height, :u, :v, :uw, :vh, :color, :mode)

  # Draws every character as a 5x5 glyph whose atlas column is its codepoint.
  class FakeFonts
    attr_reader :requests
    attr_accessor :underline_y, :line_thickness

    def initialize
      @requests = []
      @underline_y = 17
      @line_thickness = 1
    end

    def cell_width = 10
    def cell_height = 20
    def strike_y = 7
    def ligatures? = true

    def glyphs(char, variant)
      @requests << [char, variant]
      code = char.is_a?(String) ? char.ord : char
      [glyph(code)]
    end

    def ligature(text, _variant) = text == "=>" ? [glyph(999)] : nil
    def sprite(name) = glyph({ curly: 1, dotted: 2, dashed: 3 }.fetch(name))

    # Emoji have colors.
    def glyph(u) = Obentou::Font::Glyph.new(x: 1, y: 2, width: 5, height: 5, u:, v: 0, color: u >= 0x1F000)
  end

  setup do
    @fonts = FakeFonts.new
    @palette = Obentou::Palette.new
    @builder = Obentou::Gpu::RowBuilder.new(@fonts, @palette)
  end

  def build(text, params = "")
    @terminal = Obentou::Terminal.new(cols: 10, rows: 1, palette: @palette)
    @terminal.feed("\e[#{params}m#{text}")
    @row = @builder.build(@terminal.screen.lines[0])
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

  test "faint text dims color glyphs by their alpha, and only those" do
    bright, bright_letter = quads(build("🍱a").glyphs)
    faint, faint_letter = quads(build("🍱a", "2").glyphs)
    assert_equal([255, 128, 255, 255], [bright, faint, bright_letter, faint_letter].map { |quad| quad.color & 0xFF })
    style = @terminal.screen.lines[0].styles[0]
    assert_equal 128, quads(@builder.character("🍱".ord, style, 0x123456, 0))[0].color & 0xFF
    assert_equal rgba(0x123456), quads(@builder.character("a".ord, style, 0x123456, 0))[0].color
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

  data("room" => [15, 1, [15, 17]], "just enough" => [17, 1, [17, 19]], "thick" => [14, 2, [14, 18]],
       "too low" => [18, 1, [17, 19]], "at the bottom" => [18, 2, [14, 18]], "higher than the cell" => [13, 7, [0, 14]])
  test "a double underline is under the text, as far as the cell has room" do |(underline_y, thickness, expected)|
    @fonts.underline_y = underline_y
    @fonts.line_thickness = thickness
    lines = quads(build("a", "21").glyphs).select { |quad| quad.mode.zero? }
    assert_equal expected, lines.map(&:y).sort
  end

  test "underlines spaces too" do
    assert_equal 30, quads(build("a b", "4").glyphs).last.width
  end

  test "replaces ligatures" do
    assert_equal [97, 999, 98], quads(build("a=>b").glyphs).map(&:u)
    assert_equal [97, "=".ord, "=".ord], quads(build("a==").glyphs).map(&:u)
  end

  test "replaces ligatures next to characters of several codepoints" do
    assert_equal ["e".ord, 999, "e".ord], quads(build("e\u0301=>e\u0301").glyphs).map(&:u)
    assert_equal ["=".ord, ">".ord], quads(build("=\u0338>").glyphs).map(&:u)
  end

  test "strikes text where the fonts say" do
    assert_equal [@fonts.strike_y], quads(build("a", "9").glyphs).select { |quad| quad.mode.zero? }.map(&:y)
  end

  test "draws a wide character once" do
    build("弁x")
    assert_equal [1, 21], quads(@row.glyphs).map(&:x)
  end

  test "draws cells once more in one color, with their ligatures" do
    build("a=> b", "4;58:5:1")
    glyphs = quads(@builder.run_text(@terminal.screen.lines[0], 1, 4, 0x123456))
    assert_equal([[11, 999], [41, 98], [10, 0]], glyphs.map { |quad| [quad.x, quad.u] })
    assert_equal [rgba(0x123456)], glyphs.map(&:color).uniq
    assert_equal 40, glyphs.last.width
  end

  test "text that is drawn once more stays inside of its cells" do
    glyph = Obentou::Font::Glyph.new(x: -3, y: -2, width: 16, height: 30, u: 100, v: 50, color: false)
    @fonts.define_singleton_method(:glyphs) { |*| [glyph] }
    build("abc")
    first, second = quads(@builder.run_text(@terminal.screen.lines[0], 1, 2, 0))
    assert_equal [10, 0, 13, 20, 103, 52, 13, 20], first.to_h.values.first(8)
    assert_equal [17, 0, 13, 20, 100, 52, 13, 20], second.to_h.values.first(8)
  end

  # -- Placeholders of images ----------------------------------------------

  PLACEHOLDERS = { "alone" => "\u{10EEEE}", "with numbers" => "\u{10EEEE}\u0305\u030D" }.freeze

  data(PLACEHOLDERS)
  test "shows only the background of a placeholder" do |placeholder|
    build("#{placeholder}#{placeholder}", "4;9;53;5;38;5;1;58;5;7;42")
    assert_equal([[0, 20, rgba(@palette[2])]], quads(@row.backgrounds).map { |quad| [quad.x, quad.width, quad.color] })
    assert_empty @row.glyphs
    assert_empty @fonts.requests
    assert_false @row.blinking
  end

  data(PLACEHOLDERS)
  test "decorates only the text beside a placeholder" do |placeholder|
    build("ab#{placeholder}#{placeholder}c", "4;5")
    glyphs = quads(@row.glyphs)
    lines, letters = glyphs.partition { |quad| quad.v.zero? && quad.width != 5 }
    assert_equal([[0, 20], [40, 10]], lines.map { |quad| [quad.x, quad.width] })
    assert_equal [97, 98, 99], letters.map(&:u)
    assert_true @row.blinking
    build("a#{placeholder}b", "4:3")
    assert_equal([1, 21], quads(@row.glyphs).select { |quad| quad.u == 1 }.map(&:x))
  end

  data(PLACEHOLDERS)
  test "ligatures stay whole beside a placeholder, and none reaches over it" do |placeholder|
    build("=>#{placeholder}=>")
    assert_equal([[1, 999], [31, 999]], quads(@row.glyphs).map { |quad| [quad.x, quad.u] })
    build("=#{placeholder}>")
    assert_equal ["=".ord, ">".ord], quads(@row.glyphs).map(&:u)
  end

  data(PLACEHOLDERS)
  test "a placeholder shows nothing on the cursor and the selection" do |placeholder|
    build("a#{placeholder}", "4")
    line = @terminal.screen.lines[0]
    assert_empty @builder.cell_text(line.chars[1], line.styles[1], 0, 10, 10)
    assert_equal([10], quads(@builder.run_text(line, 0, 2, 0)).reject { |quad| quad.width == 5 }.map(&:width))
  end
end
