# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class FontIntegrationTest < Test::Unit::TestCase
  setup do
    @fonts = Obentou::Font::Collection.new(size: 28)
  rescue Obentou::Native::MissingLibrary, Obentou::Font::NotFound => e
    omit(e.message)
  end

  teardown { @fonts&.close }

  test "measures a plausible cell" do
    assert_true @fonts.cell_width.between?(10, 28)
    assert_true @fonts.cell_height.between?(28, 60)
    assert_operator @fonts.underline_y, :<, @fonts.cell_height
  end

  test "rasterizes and caches a glyph" do
    glyph = @fonts.glyphs("g".ord, 0).first
    assert_operator glyph.height, :>, 5
    assert_same @fonts.glyphs("g".ord, 0), @fonts.glyphs("g".ord, 0)
    assert_equal 1, @fonts.mask_atlas.take_uploads.size
  end

  test "variants look different" do
    pixels = (0..3).map do |variant|
      @fonts.glyphs("R".ord, variant)
      @fonts.mask_atlas.take_uploads.last
    end
    assert_equal 4, pixels.map(&:last).uniq.size
  end

  test "a glyph stays inside its row" do
    "gjÅ|_".each_char do |char|
      glyph = @fonts.glyphs(char.ord, 0).first
      assert_operator glyph.y, :>=, -2, char
      assert_operator glyph.y + glyph.height, :<=, @fonts.cell_height + 2, char
    end
  end

  test "forgets everything when the atlas is full" do
    generation = @fonts.generation
    (0x21..0x24FF).each do |code|
      (0..3).each { |variant| @fonts.glyphs(code, variant) }
      break if @fonts.full?
    end
    omit("the fonts here do not fill the atlas") unless @fonts.full?
    @fonts.start_over
    assert_false @fonts.full?
    assert_operator @fonts.generation, :>, generation
    assert_not_empty @fonts.glyphs("a".ord, 0)
  end

  test "leaves out whole characters when the atlas is full" do
    @fonts.close
    @fonts = Obentou::Font::Collection.new(size: 28, atlas_size: 64)
    glyphs = ("A".."Z").map { |char| @fonts.glyphs(char.ord, 0) }
    assert_true @fonts.full?
    assert_not_empty glyphs.first
    assert_empty glyphs.last
    assert_same glyphs.last, @fonts.glyphs("Z".ord, 0)
  end

  # The pixels of every variant of a character, and where they are in the cell.
  def variants(char, atlas)
    (0..3).map do |variant|
      glyphs = @fonts.glyphs(char.length == 1 ? char.ord : char, variant)
      [glyphs.map { |glyph| [glyph.x, glyph.y, glyph.color] }, atlas.take_uploads.map(&:last)]
    end
  end

  # True when the font can be slanted and has the character.
  def outlines?(source, codepoint)
    face = Obentou::Font::Face.load(source) or return false
    (face.scalable? && face.covers?(codepoint)).tap { face.close }
  end

  test "imitates the variants of a font for another script" do
    sources = Obentou::Font::Locator.new.fallbacks
    omit("no font here has Japanese characters") unless sources.any? { |source| outlines?(source, "語".ord) }
    assert_equal 4, variants("語", @fonts.mask_atlas).uniq.size
  end

  test "no variant of a font for another script is smaller than the regular one" do
    sources = Obentou::Font::Locator.new.fallbacks
    omit("no font here has Hebrew characters") unless sources.any? { |source| outlines?(source, "ש".ord) }
    heights = (0..3).map { |variant| @fonts.glyphs("ש".ord, variant).first.height }
    assert_equal heights.first, heights.min, heights.inspect
  end

  data("one codepoint" => "🍱", "text form" => "🍱\uFE0E", "sequence" => "👩‍🚀")
  test "an emoji looks the same in every variant" do |char|
    pictures = variants(char, @fonts.color_atlas)
    omit("no color font here") unless pictures.first.first.any?(&:last)
    assert_equal 1, pictures.uniq.size
  end

  test "reports a font that does not exist" do
    omit("fontconfig always finds a substitute") unless Obentou::Platform.macos?
    assert_raise(Obentou::Font::NotFound) { Obentou::Font::Collection.new(size: 28, family: "No Such Font") }
  end
end

# Uses fonts that it writes itself, so every system gives the same pixels.
class BitmapFontTest < Test::Unit::TestCase
  Font = Obentou::Font
  LETTER_A = %w[FF 81 81 FF 81 81 81 81].freeze
  TEXT = (%w[81] * 8).freeze
  EMOJI = (%w[FF] * 8).freeze

  # A locator with only the given fonts.
  Fonts = Data.define(:main, :bold, :italic, :fallbacks, :emoji) do
    def default_family = "main"
    def family(_name) = [main, bold, italic, nil]
  end

  # Treats texts that start with "=" as ligatures, and notes what it loads.
  class FakeLigatures < Font::Collection
    attr_reader :loaded

    def load_ligature(text, _variant)
      (@loaded ||= []) << text
      [Font::Collection::NOTHING] if text.start_with?("=")
    end
  end

  setup do
    @directory = Dir.mktmpdir
    Obentou::Native::FreeType.load
  rescue Obentou::Native::MissingLibrary => e
    omit(e.message)
  end

  teardown do
    @fonts&.close
    FileUtils.remove_entry(@directory)
  end

  # Writes a font with 8x8 glyphs, each a list of rows in hexadecimal.
  def write_font(name, glyphs)
    characters = glyphs.map do |char, rows|
      ["STARTCHAR #{char.ord}", "ENCODING #{char.ord}", "SWIDTH 1000 0", "DWIDTH 8 0", "BBX 8 8 0 0", "BITMAP", *rows,
       "ENDCHAR"]
    end
    path = File.join(@directory, "#{name}.bdf")
    File.write(path, [<<~HEADER, *characters, "ENDFONT", ""].flatten.join("\n"))
      STARTFONT 2.1
      FONT -a-#{name}-Medium-R-Normal--8-80-75-75-C-80-ISO10646-1
      SIZE 8 75 75
      FONTBOUNDINGBOX 8 8 0 0
      STARTPROPERTIES 3
      FAMILY_NAME "#{name}"
      FONT_ASCENT 8
      FONT_DESCENT 0
      ENDPROPERTIES
      CHARS #{glyphs.size}
    HEADER
    Font::Source.new(path:, index: 0)
  end

  def render(rows, **)
    face = Font::Face.load(write_font("letters", { "A" => rows }), pixel_size: 8)
    face.render(face.glyph_index("A".ord), **)
  ensure
    face&.close
  end

  def picture(bitmap) = bitmap.pixels.unpack("a#{bitmap.width}" * bitmap.height).map { |row| row.tr("\0\xFF".b, ".#") }

  def collection(main:, bold: nil, italic: nil, fallbacks: [], emoji: nil, type: Font::Collection, **)
    @fonts = type.new(size: 8, ligatures: false, locator: Fonts.new(main:, bold:, italic:, fallbacks:, emoji:), **)
  end

  # The rows, in hexadecimal, of what the collection draws for a character.
  def drawn(char, variant = 0)
    @fonts.glyphs(char.length == 1 ? char.ord : char, variant)
    @fonts.mask_atlas.take_uploads.map do |_, _, width, _, pixels|
      pixels.tr("\0\xFF".b, "01").scan(/.{#{width}}/).map { |row| format("%02X", row.to_i(2)) }
    end
  end

  test "reads bitmaps with one bit per pixel" do
    bitmap = render(LETTER_A)
    assert_not_nil bitmap
    assert_equal [8, 8, 0, 8, false], [bitmap.width, bitmap.height, bitmap.left, bitmap.top, bitmap.color]
    assert_equal %w[######## #......# #......# ######## #......# #......# #......# #......#], picture(bitmap)
  end

  test "imitates bold with one bit per pixel" do
    bitmap = render(LETTER_A, bold: true, italic: true)
    assert_not_nil bitmap
    assert_equal %w[######### ##.....## ##.....## ######### ##.....## ##.....## ##.....## ##.....##], picture(bitmap)
  end

  test "measures the cells of a font made of bitmaps" do
    collection(main: write_font("main", { "0" => LETTER_A }))
    assert_equal [8, 8], [@fonts.cell_width, @fonts.cell_height]
  end

  test "takes the text form of an emoji from another font" do
    emoji = write_font("emoji", { "⌚" => EMOJI, "1" => EMOJI, "\u20E3" => EMOJI })
    main = write_font("main", { "0" => LETTER_A, "1" => LETTER_A })
    collection(main:, emoji:, fallbacks: [emoji, write_font("text", { "⌚" => TEXT })])
    assert_equal [EMOJI], drawn("⌚")
    assert_equal [EMOJI], drawn("⌚\uFE0F")
    assert_equal [EMOJI], drawn("1\uFE0F\u20E3").uniq
    assert_equal [TEXT], drawn("⌚\uFE0E")
  end

  test "prefers the main font for the text form of an emoji" do
    collection(main: write_font("main", { "0" => LETTER_A, "⌚" => LETTER_A }),
               emoji: write_font("emoji", { "⌚" => EMOJI }), fallbacks: [write_font("text", { "⌚" => TEXT })])
    assert_equal [LETTER_A], drawn("⌚\uFE0E")
  end

  test "takes the text form of an emoji from the emoji font when no other has it" do
    collection(main: write_font("main", { "0" => LETTER_A }), emoji: write_font("emoji", { "⌚" => EMOJI }),
               fallbacks: [write_font("text", { "x" => TEXT })])
    assert_equal [EMOJI], drawn("⌚\uFE0E")
  end

  test "leaves out a cluster when only a part of it fits on the atlas" do
    collection(main: write_font("main", { "0" => LETTER_A, "x" => LETTER_A, "\u0301" => TEXT }), atlas_size: 9)
    assert_empty @fonts.glyphs("x\u0301", 0)
    assert_true @fonts.full?
    @fonts.start_over
    assert_equal 1, @fonts.glyphs("x".ord, 0).size
    assert_false @fonts.full?
  end

  SOLID_BOLD = (%w[1FF] * 8).freeze # EMOJI, one pixel wider.

  test "makes bold italic from the italic face, then from the bold one, then from the regular one" do
    main = write_font("main", { "0" => LETTER_A })
    bold = write_font("bold", { "0" => TEXT })
    collection(main:, bold:, italic: write_font("italic", { "0" => EMOJI }))
    assert_equal [SOLID_BOLD], drawn("0", 3)
    @fonts.close
    collection(main:, bold:)
    assert_equal [TEXT], drawn("0", 3)
    @fonts.close
    collection(main: write_font("solid", { "0" => EMOJI }))
    assert_equal [SOLID_BOLD], drawn("0", 3)
  end

  test "imitates bold for a fallback font, also when the main font has a bold face" do
    main = write_font("main", { "0" => LETTER_A })
    fallbacks = [write_font("other", { "x" => EMOJI })]
    [nil, write_font("bold", { "0" => TEXT })].each do |bold|
      collection(main:, bold:, fallbacks:)
      assert_equal [EMOJI], drawn("x")
      assert_equal [SOLID_BOLD], drawn("x", 1)
      @fonts.close
    end
  end

  test "forgets old texts without a ligature, but not the ligatures" do
    collection(main: write_font("main", { "0" => LETTER_A }), type: FakeLigatures)
    texts = Array.new(Font::Collection::PLAIN_TEXT_LIMIT + 1) { |index| "-#{index}" }
    2.times { @fonts.ligature("=>", 0) }
    texts.each { |text| 2.times { assert_nil @fonts.ligature(text, 0) } }
    assert_equal ["=>", *texts], @fonts.loaded
    @fonts.ligature("=>", 0)
    @fonts.ligature(texts.last, 0)
    assert_equal texts.size + 1, @fonts.loaded.size
    @fonts.ligature(texts.first, 0)
    assert_equal texts.first, @fonts.loaded.last
    assert_equal texts.size + 2, @fonts.loaded.size
  end
end
