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

# The rows across the window: the list, the bar and the status.
class OverlayRowsTest < Test::Unit::TestCase
  Quad = OverlayTest::Quad
  Glyph = Data.define(:row, :column, :char, :color)

  COLS = 10
  ROWS = 4
  WIDTH = OverlayTest::WIDTH
  HEIGHT = OverlayTest::HEIGHT
  PADDING = 3
  WINDOW = (COLS * WIDTH) + (PADDING * 2) + 5
  MEGABYTE = 1024 * 1024

  setup do
    @palette = Obentou::Palette.new
    @fonts = OverlayTest::FakeFonts.new
    @builder = Obentou::Gpu::RowBuilder.new(@fonts, @palette)
    @overlay = Obentou::Gpu::Overlay.new(@fonts, @palette, @builder)
  end

  THEMES = Obentou::Theme.names.to_h { |name| [name.to_s, name] }
  def use_theme(name) = @palette.apply(Obentou::Theme.fetch(name))

  def build(cols: COLS, rows: ROWS, **)
    view = Obentou::Gpu::View.new(width: WINDOW, height: 200, padding: PADDING, **)
    quads = @overlay.build(view, cols, rows).flat_map do |y, data|
      data.unpack(Obentou::Gpu::RowBuilder::FORMAT * (data.bytesize / 24)).each_slice(10).map do |values|
        Quad.new(*values).then { |quad| quad.with(y: quad.y + y) }
      end
    end
    @backgrounds, glyphs = quads.partition { |quad| quad.uw.zero? }
    @glyphs = glyphs.map { |quad| Glyph.new(quad.y / HEIGHT, quad.x / WIDTH, [quad.u].pack("U"), quad.color >> 8) }
  end

  # What is written in the rows: { row => text }, with a dot for each empty column before a character.
  def texts
    @glyphs.group_by(&:row).transform_values do |glyphs|
      glyphs.each_with_object(+"") do |glyph, text|
        width = text.each_char.sum { |char| Obentou::Width.of(char) }
        text << ("." * (glyph.column - width)) << glyph.char
      end
    end
  end

  def background(row) = @backgrounds.find { |quad| quad.y == row * HEIGHT }.color >> 8

  def contrast(one, other)
    low, high = [one, other].map do |color|
      [[16, 0.2126], [8, 0.7152], [0, 0.0722]].sum do |shift, weight|
        weight * ((((color >> shift) & 255) / 255.0)**2.2)
      end
    end.minmax
    (high + 0.05) / (low + 0.05)
  end

  def items(*texts) = texts.map { |text| [text, nil, :item] }

  test "a list is directly above the bar" do
    build(list: items("a", "b"), bar: ["find", nil])
    assert_equal({ 1 => "a", 2 => "b", 3 => "find" }, texts)
  end

  test "a list without a bar ends in the last row" do
    build(list: items("a", "b"))
    assert_equal({ 2 => "a", 3 => "b" }, texts)
  end

  test "entries above the top of the grid are left out" do
    build(list: items(*"a".."f"))
    assert_equal({ 0 => "c", 1 => "d", 2 => "e", 3 => "f" }, texts)
    build(list: items(*"a".."f"), bar: ["find", nil])
    assert_equal({ 0 => "d", 1 => "e", 2 => "f", 3 => "find" }, texts)
    build(list: items("a"), bar: ["find", nil], rows: 1)
    assert_equal({ 0 => "find" }, texts)
  end

  test "a list and the status fill the width of the window" do
    build(list: [["a", "b", :item], ["", nil, :chosen]], status: "")
    assert_equal([[-PADDING, 2], [-PADDING, 3], [-PADDING, 4]], @backgrounds.map { |quad| [quad.x, quad.y / HEIGHT] })
    assert_equal([[WINDOW, HEIGHT, 255]], @backgrounds.map { |quad| [quad.width, quad.height, quad.color & 255] }.uniq)
  end

  data("both fit" => ["abc", "xy", "abc.....xy"],
       "one blank between them" => ["abcdefg", "xy", "abcdefg.xy"],
       "the text would touch the note" => ["abcdefgh", "xy", "abcdef….xy"],
       "the text is long" => ["abcdefghijklmn", "xy", "abcdef….xy"],
       "too long without a note" => ["abcdefghijk", nil, "abcdefghi…"],
       "as long as the row" => ["abcdefghij", nil, "abcdefghij"],
       "an empty note" => ["abcdefghij", "", "abcdefghij"],
       "a wide character does not fit" => ["弁当弁当弁当", nil, "弁当弁当…"],
       "a wide character before the note" => ["弁当弁当", "xyz", "弁当…..xyz"],
       "a wide note" => ["ab", "弁当", "ab....弁当"],
       "half of the row is left for the text" => ["abcdefghijk", "wxyz", "abcd….wxyz"],
       "too narrow for both" => %w[abcdefg vwxyz abcdefg],
       "the note alone is too long" => %w[ab 0123456789x ab],
       "a long note beside a short text" => ["ab", "0123456", "ab.0123456"],
       "a long note would touch the text" => %w[ab 01234567 ab])
  test "the text of an entry gives way to its note" do |(text, note, expected)|
    build(list: [[text, note, :item]])
    assert_equal({ 3 => expected }, texts)
  end

  test "a narrow grid shows what fits" do
    build(list: [["abc", "x", :chosen]], status: "弁当", cols: 1)
    assert_equal({ 3 => "…", 4 => "…" }, texts)
  end

  test "the status is below the grid, and shows its beginning" do
    build(status: "abc")
    assert_equal({ 4 => "abc" }, texts)
    build(status: "abcdefghijklmn", bar: ["find", 4])
    assert_equal({ 3 => "find", 4 => "abcdefghi…" }, texts)
  end

  test "the status does not change the bar" do
    bar = build(bar: ["find", 2])
    glyphs = @glyphs
    backgrounds = @backgrounds
    build(bar: ["find", 2], status: "find")
    assert_equal bar, @glyphs.first(4)
    assert_equal glyphs.size * 2, @glyphs.size
    assert_equal backgrounds.size + 1, @backgrounds.size
  end

  data(THEMES)
  test "the entries, the status and the bar have legible colors of their own" do |theme|
    use_theme(theme)
    build(list: [["a", "b", :item], ["c", "d", :chosen]], bar: ["e", nil], status: "f")
    rows = (1..4).map { |row| background(row) }
    assert_equal 5, [@palette.background, *rows].uniq.size
    item, chosen, bar, status = rows
    assert_operator contrast(chosen, item), :>=, 1.5
    assert_operator contrast(status, @palette.background), :<, contrast(bar, @palette.background)
    @glyphs.each { |glyph| assert_operator contrast(glyph.color, background(glyph.row)), :>=, 3, glyph.char }
    [1, 2].each do |row|
      text, note = @glyphs.select { |glyph| glyph.row == row }.map { |glyph| contrast(glyph.color, background(row)) }
      assert_operator note, :<, text
    end
  end

  data("background" => :background, "foreground" => :foreground)
  test "the chosen entry can be seen whatever colors a program sets" do |name|
    use_theme(:obentou)
    (0..15).each { |index| @palette[index] = @palette.public_send(name) }
    build(list: [["a", nil, :item], ["b", nil, :chosen]])
    assert_operator contrast(background(2), background(3)), :>=, 1.5
    assert_operator contrast(@glyphs.last.color, background(3)), :>=, 3
  end

  data("control characters" => ["a\e[31m\n\u009Fb", "a [31m  b"], "invalid" => ["a\xFFb", "a\uFFFDb"],
       "binary" => ["a\xE5\xBC\x81\xFF".b, "a弁\uFFFD"])
  test "broken text does no harm" do |(text, expected)|
    build(list: [[text, nil, :item], ["", text, :item]], status: text)
    expected = expected.tr(" ", ".")
    assert_equal [expected, expected], texts.values_at(2, 4)
    assert_true texts[3].end_with?(expected)
  end

  data("letters" => "a" * MEGABYTE, "wide" => "弁" * (MEGABYTE / 3), "invalid" => "\xFF" * MEGABYTE,
       "marks on one letter" => "a#{"\u0301" * (MEGABYTE / 2)}",
       "characters without width" => "\u200B" * (MEGABYTE / 3))
  test "of a very long text, only the beginning is read" do |text|
    view = { list: [[text, nil, :item], ["a", text, :chosen]], status: text }
    build(**view)
    before = GC.stat(:total_allocated_objects)
    build(**view)
    assert_operator GC.stat(:total_allocated_objects) - before, :<, 10_000
    assert_true texts[4].end_with?("…")
    assert_equal "a", texts[3]
    assert_operator @fonts.requests.map { |char| char.is_a?(String) ? char.length : 1 }.max, :<, 1000
  end

  data("bar" => { bar: ["a 🏽b", nil] }, "list" => { list: [["a 🏽b", nil, :item]] },
       "status" => { status: "a 🏽b" }, "label" => { labels: [[0, 0, "a 🏽b", :hint]] },
       "preedit" => { bar: ["", nil], preedit: "a 🏽b" })
  test "a skin tone that belongs to no character has columns of its own" do |view|
    build(**view)
    assert_equal [0, 2, 4], @glyphs.map(&:column)
    assert_equal "a🏽b".codepoints, @fonts.requests
  end

  test "a skin tone that belongs to no character is cut off without the character before it" do
    build(status: "abcdefg- 🏽")
    assert_equal({ 4 => "abcdefg-.…" }, texts)
  end

  test "of a long preedit, a skin tone can be the first that is visible" do
    build(bar: ["", nil], preedit: "a 🏽bcdefghi")
    assert_equal [0, *2..9], @glyphs.map(&:column)
    assert_equal "🏽bcdefghi".codepoints, @fonts.requests
  end

  test "without a list and a status there is nothing to do" do
    build
    assert_empty @backgrounds
    assert_empty @fonts.requests
  end
end
