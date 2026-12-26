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

  data("pepper" => "\u{1F336}", "detective" => "\u{1F575}", "rainbow flag" => "\u{1F3F3}\u200D\u{1F308}",
       "pointing up" => "\u{261D}\u{1F3FD}", "ball" => "\u{26F9}\u{1F3FD}")
  test "draws every emoji that the emoji font has as one picture" do |char|
    omit("other systems can have a text font with it") unless Obentou::Platform.macos?
    assert_equal([true], @fonts.glyphs(char.length == 1 ? char.ord : char, 0).map(&:color))
  end

  data("no such sequence" => ["👩\u200D🍱", 2], "no such family" => ["👩\u200D🍱\u200D🚀", 3])
  test "draws the pictures of an unknown emoji sequence next to each other" do |(char, count)|
    omit("other systems can have another emoji font") unless Obentou::Platform.macos?
    glyphs = @fonts.glyphs(char, 0)
    assert_equal count, glyphs.size
    glyphs.each_cons(2) { |a, b| assert_operator a.x + a.width, :<=, b.x }
    assert_operator glyphs.last.x + glyphs.last.width, :<=, @fonts.cell_width * 2
  end

  data("digit" => "1\uFE0F", "number sign" => "#\uFE0F", "flag of no country" => "\u{1F1FD}\u{1F1FD}")
  test "draws every text that is an emoji by its codepoints" do |char|
    assert_not_empty @fonts.glyphs(char, 0)
  end

  data("accent on a wide letter" => "\u{FB00}\u0301", "vowel before a letter" => "नि", "vowel around a letter" => "ਸਿ",
       "accent beside a letter" => "語\u3099")
  test "a letter with marks from another font stays in its cells" do |char|
    omit("other systems have other fonts") unless Obentou::Platform.macos?
    glyphs = @fonts.glyphs(char, 0)
    assert_operator glyphs.size, :>, 1
    room = Obentou::Width.of(char) * @fonts.cell_width
    glyphs.each do |glyph|
      assert_operator glyph.x, :>=, 0
      assert_operator glyph.x + glyph.width, :<=, room + 1
    end
  end

  test "leaves out a mark that no font has" do
    omit("other systems can have a font with it") unless Obentou::Platform.macos?
    assert_equal 1, @fonts.glyphs("a\u1AB0", 0).size
  end

  test "uses a family that has only a bold face" do
    omit("the font is part of macOS") unless Obentou::Platform.macos?
    @fonts.close
    @fonts = Obentou::Font::Collection.new(size: 28, family: "DIN Alternate")
    pictures = variants("R", @fonts.mask_atlas).map(&:last)
    assert_equal pictures[0], pictures[1]
    assert_equal pictures[2], pictures[3]
    assert_not_equal pictures[0], pictures[2]
  end

  data("Khmer" => "ក", "Sinhala" => "ක", "Ethiopic" => "አ", "Myanmar" => "က", "Cherokee" => "Ꭰ", "Yi" => "ꀀ",
       "Inuktitut" => "ᐁ", "N'Ko" => "ߊ", "Balinese" => "ᬅ", "Javanese" => "ꦄ", "Thaana" => "ހ", "Syriac" => "ܐ",
       "Mongolian" => "ᠠ", "Tifinagh" => "ⴰ", "Bengali" => "ৎ", "Telugu" => "ఽ", "Oriya" => "ଵ",
       "Kannada" => "ಽ", "Malayalam" => "ഽ", "Tibetan" => "ཪ", "Arabic" => "ࢠ", "Devanagari" => "ऄ",
       "Armenian" => "֏", "bitcoin" => "₿", "lari" => "₾")
  test "finds the letters of other scripts" do |letter|
    omit("the fonts are part of macOS") unless Obentou::Platform.macos?
    faces = Obentou::Font::Locator.new.fallbacks.lazy.filter_map { |source| Obentou::Font::Face.load(source) }
    found = faces.any? { |face| face.covers?(letter.ord).tap { face.close } }
    assert_true found
  end

  test "finds the styles inside of a variable font" do
    locator = Obentou::Font::Locator.new(platform: :macos)
    begin
      sources = locator.family(".SF NS Mono")
    rescue Obentou::Font::NotFound
      omit("the font is part of macOS")
    end
    styles = sources.map do |source|
      face = Obentou::Font::Face.load(source) if source
      face&.style_name.tap { face&.close }
    end
    assert_equal ["Regular", "Bold", "Regular Italic", "Bold Italic"], styles
    @fonts.close
    @fonts = Obentou::Font::Collection.new(size: 28, family: ".SF NS Mono")
    assert_equal 4, variants("R", @fonts.mask_atlas).map(&:last).uniq.size
  end

  test "a line through text stays in the middle of it, whatever the height of a line" do
    distances = [1.0, 1.2, 1.5, 2.0, 3.0].map do |line_height|
      @fonts.close
      @fonts = Obentou::Font::Collection.new(size: 28, line_height:)
      @fonts.underline_y - @fonts.strike_y
    end
    assert_operator distances.max - distances.min, :<=, 1, distances.inspect
    assert_operator distances.min, :>, 5
  end

  test "reports a font that does not exist" do
    assert_raise(Obentou::Font::NotFound) { Obentou::Font::Collection.new(size: 28, family: "No Such Font") }
  end
end

# Fonts that the tests write themselves, so every system gives the same pixels.
module BitmapFonts
  Font = Obentou::Font
  LETTER_A = %w[FF 81 81 FF 81 81 81 81].freeze
  TEXT = (%w[81] * 8).freeze
  EMOJI = (%w[FF] * 8).freeze

  # A locator with only the given fonts.
  Fonts = Data.define(:main, :bold, :italic, :fallbacks, :emoji) do
    def default_family = "main"
    def family(_name) = [main, bold, italic, nil]
  end

  def setup
    @directory = Dir.mktmpdir
    Obentou::Native::FreeType.load
  rescue Obentou::Native::MissingLibrary => e
    omit(e.message)
  end

  def teardown
    @fonts&.close
    FileUtils.remove_entry(@directory)
  end

  # Writes a font with 8x8 glyphs, each a list of rows in hexadecimal. They start +left+ pixels after their origin.
  # +marks+ have no width of their own: they are drawn over the character before them.
  def write_font(name, glyphs, left: 0, marks: "", height: 8, weight: "Medium")
    characters = glyphs.map do |char, rows|
      advance, start = marks.include?(char) ? [0, -8] : [8, left]
      ["STARTCHAR #{char.ord}", "ENCODING #{char.ord}", "SWIDTH #{advance * 125} 0", "DWIDTH #{advance} 0",
       rows.empty? ? "BBX 0 0 0 0" : "BBX 8 #{rows.size} #{start} 0", "BITMAP", *rows, "ENDCHAR"]
    end
    path = File.join(@directory, "#{name}.bdf")
    File.write(path, [<<~HEADER, *characters, "ENDFONT", ""].flatten.join("\n"))
      STARTFONT 2.1
      FONT -a-#{name}-#{weight}-R-Normal--#{height}-80-75-75-C-80-ISO10646-1
      SIZE #{height} 75 75
      FONTBOUNDINGBOX 8 #{height} 0 0
      STARTPROPERTIES 4
      FAMILY_NAME "#{name}"
      WEIGHT_NAME "#{weight}"
      FONT_ASCENT #{height}
      FONT_DESCENT 0
      ENDPROPERTIES
      CHARS #{glyphs.size}
    HEADER
    Font::Source.new(path:, index: 0)
  end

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

  # Notes how often a function of FreeType is called while the block runs.
  def calls_of(name)
    count = 0
    library = Obentou::Native::FreeType
    original = library.method(name)
    library.define_singleton_method(name) { |*arguments| original.call(*arguments).tap { count += 1 } }
    yield
    count
  ensure
    library.define_singleton_method(name, original)
  end

  # Runs the block as on a system that has no HarfBuzz, if asked to.
  def with_harfbuzz(available)
    library = Obentou::Native::HarfBuzz
    omit("HarfBuzz is not installed") if available && !library.load
    loaded = library.load
    library.instance_variable_set(:@loaded, available)
    yield
  ensure
    library.instance_variable_set(:@loaded, loaded)
  end

  HARFBUZZ = { "with HarfBuzz" => true, "without HarfBuzz" => false }.freeze
  MARK = (%w[18] * 8).freeze
end

class BitmapFontTest < Test::Unit::TestCase
  include BitmapFonts

  # Treats texts that start with "=" as ligatures, and notes what it loads.
  class FakeLigatures < Font::Collection
    attr_reader :loaded

    def load_ligature(text, _variant)
      (@loaded ||= []) << text
      [NOTHING] if text.start_with?("=")
    end
  end

  def render(rows, **)
    face = Font::Face.load(write_font("letters", { "A" => rows }), pixel_size: 8)
    face.render(face.glyph_index("A".ord), **)
  ensure
    face&.close
  end

  def picture(bitmap) = bitmap.pixels.unpack("a#{bitmap.width}" * bitmap.height).map { |row| row.tr("\0\xFF".b, ".#") }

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

  data("normal size" => [8, 1], "larger" => [56, 1], "much larger" => [400, 1])
  test "lines fit in the cells of a font that has only small bitmaps" do |(size, expected)|
    main = write_font("main", { "0" => LETTER_A })
    locator = Fonts.new(main:, bold: nil, italic: nil, fallbacks: [], emoji: nil)
    @fonts = Font::Collection.new(size:, ligatures: false, locator:)
    assert_equal [8, expected], [@fonts.cell_height, @fonts.line_thickness]
    assert_true @fonts.underline_y.between?(0, 7)
  end

  data("right" => 5, "left" => -3)
  test "a character from another font stays in its cell" do |left|
    main = write_font("main", { "0" => LETTER_A, "m" => LETTER_A }, left:)
    collection(main:, fallbacks: [write_font("other", { "x" => TEXT }, left:)])
    assert_equal([0], @fonts.glyphs("x".ord, 0).map(&:x))
    assert_equal([left], @fonts.glyphs("m".ord, 0).map(&:x), "the main font may leave the cell")
  end

  test "a character from another font is not higher than its cell" do
    collection(main: write_font("main", { "0" => LETTER_A }),
               fallbacks: [write_font("high", { "x" => %w[FF] * 16 }, height: 16)])
    glyph = @fonts.glyphs("x".ord, 0).first
    assert_equal [0, 8, 4], [glyph.y, glyph.height, glyph.width]
  end

  test "bold is not imitated for a face that is bold" do
    bold = write_font("bold", { "0" => EMOJI }, weight: "Bold")
    collection(main: bold)
    assert_equal [[EMOJI], [EMOJI]], [drawn("0"), drawn("0", 1)]
    @fonts.close
    collection(main: write_font("main", { "x" => LETTER_A }), fallbacks: [bold])
    assert_equal [EMOJI], drawn("0", 1)
  end

  # What fontconfig answers when there is no emoji font is just another font.
  test "takes only a font with emoji for the emoji font" do
    text = write_font("text", { "a" => TEXT })
    emoji = write_font("emoji", { "a" => TEXT, "😀" => EMOJI })
    { text => nil, emoji => emoji }.each do |answer, expected|
      locator = Font::Locator.new(platform: :linux)
      locator.define_singleton_method(:fontconfig) { |*| [answer] }
      assert_equal expected, locator.emoji
    end
  end

  test "closes a face when its use fails" do
    source = write_font("main", { "0" => LETTER_A })
    closed = calls_of(:done_face) do
      assert_raise(RuntimeError) { Font::Face.with(source) { raise "no" } }
    end
    assert_equal 1, closed
  end

  # A program can print a million different characters, and each is looked for in every font.
  test "a face forgets the oldest of too many characters" do
    face = Font::Face.load(write_font("main", { "0" => LETTER_A }))
    codes = (0x4E00..).first(Font::Face::INDEX_LIMIT)
    asked = calls_of(:char_index) { 2.times { [48, *codes].each { |code| face.glyph_index(code) } } }
    face.close
    assert_operator asked, :>, codes.size + 1
    assert_operator asked, :<=, (codes.size + 1) * 2
  end

  test "takes an emoji that the emoji font cannot draw from another font" do
    main = write_font("main", { "0" => LETTER_A, "1" => LETTER_A })
    emoji = write_font("emoji", { "1" => [], "⌚" => [], "⌛" => [], "a" => EMOJI })
    collection(main:, emoji:, fallbacks: [emoji, write_font("text", { "⌚" => TEXT })])
    assert_equal [LETTER_A], drawn("1\uFE0F")
    assert_equal [TEXT], drawn("⌚")
    assert_equal [LETTER_A], drawn("⌛"), "the first glyph stands for a missing one"
  end

  test "forgets the oldest of too many characters" do
    collection(main: write_font("main", { "0" => LETTER_A, " " => [] }))
    selectors = [*0xFE00..0xFE0F, *0xE0100..0xE01EF]
    texts = selectors.product(selectors).first(Font::Collection::GLYPH_LIMIT).map { |codes| [32, *codes].pack("U*") }
    first = @fonts.glyphs(texts.first, 0)
    texts.each { |text| @fonts.glyphs(text, 0) }
    assert_same first, @fonts.glyphs(texts.first, 0)
    @fonts.glyphs("0".ord, 0)
    assert_not_same first, @fonts.glyphs(texts.first, 0)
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

  test "takes any character from the emoji font when no other has it, and only then" do
    main = write_font("main", { "0" => LETTER_A })
    emoji = write_font("emoji", { "\u{1F336}" => EMOJI, "\u{1F3F3}" => EMOJI, "\u{1F308}" => EMOJI })
    collection(main:, emoji:)
    assert_equal [EMOJI], drawn("\u{1F336}")
    assert_equal [EMOJI], drawn("\u{1F3F3}\u200D\u{1F308}").uniq
    @fonts.close
    collection(main:, emoji:, fallbacks: [emoji, write_font("text", { "\u{1F336}" => TEXT })])
    assert_equal [TEXT], drawn("\u{1F336}")
  end

  test "takes an emoji with a skin tone from the emoji font" do
    collection(main: write_font("main", { "0" => LETTER_A, "\u261D" => LETTER_A }),
               emoji: write_font("emoji", { "\u261D" => EMOJI, "\u{1F3FD}" => EMOJI }))
    assert_equal [LETTER_A], drawn("\u261D")
    assert_equal [EMOJI], drawn("\u261D\u{1F3FD}").uniq
  end

  data(HARFBUZZ)
  test "takes a character and its marks from a font that has all of them" do |available|
    main = write_font("main", { "0" => LETTER_A, "a" => LETTER_A, "\u0301" => MARK })
    collection(main:, fallbacks: [write_font("part", { "\u20D0" => EMOJI }),
                                  write_font("all", { "a" => TEXT, "\u20D0" => MARK, "\u0301" => EMOJI })])
    with_harfbuzz(available) do
      assert_equal [TEXT, MARK], drawn("a\u20D0")
      assert_equal [LETTER_A, MARK], drawn("a\u0301"), "the main font comes first"
      assert_equal [LETTER_A], drawn("a\u{E0100}"), "a selector is not a mark"
    end
  end

  data(HARFBUZZ)
  test "draws marks over their character and not over the one before it" do |available|
    marks = "\u20D0\u20E3"
    glyphs = { "0" => LETTER_A, "a" => LETTER_A, "\u20D0" => MARK, "\u20E3" => MARK }
    collection(main: write_font("main", glyphs, marks:))
    with_harfbuzz(available) { assert_equal([0, 0, 0], @fonts.glyphs("a\u20D0\u20E3", 0).map(&:x)) }
  end

  data(HARFBUZZ)
  test "letters that share their cells are next to each other" do |available|
    text = "\uFF8A\uFF9F" # A narrow ha with its voicing mark.
    collection(main: write_font("main", { "0" => LETTER_A, "\uFF8A" => TEXT, "\uFF9F" => MARK }))
    with_harfbuzz(available) { assert_equal([0, 8], @fonts.glyphs(text, 0).map(&:x)) }
  end

  data(HARFBUZZ)
  test "shows the letters of a flag that no font has" do |available|
    collection(main: write_font("main", { "0" => EMOJI, "B" => LETTER_A, "R" => TEXT }))
    with_harfbuzz(available) do
      assert_equal([0, 8], @fonts.glyphs("\u{1F1E7}\u{1F1F7}", 0).map(&:x))
      @fonts.start_over
      assert_equal [LETTER_A, TEXT], drawn("\u{1F1E7}\u{1F1F7}")
      assert_equal [LETTER_A], drawn("\u{1F1E7}")
    end
  end

  data(HARFBUZZ)
  test "leaves out marks that no font has, but not the character" do |available|
    box = EMOJI # FreeType draws the first character of these fonts for a missing one.
    collection(main: write_font("main", { "0" => box, "a" => LETTER_A, "\u0301" => MARK }),
               fallbacks: [write_font("other", { "\u20D0" => TEXT, "b" => TEXT })])
    with_harfbuzz(available) do
      assert_equal [LETTER_A], drawn("a\u20D0")
      assert_equal [LETTER_A, MARK], drawn("a\u20D0\u0301")
      assert_equal [TEXT], drawn("b\u0301")
      assert_equal [box], drawn("c\u0301")
      assert_equal [box], drawn("c")
    end
  end

  data(HARFBUZZ)
  test "takes a letter with its mark in one piece from the main font" do |available|
    collection(main: write_font("main", { "0" => TEXT, "e" => TEXT, "é" => LETTER_A }),
               fallbacks: [write_font("other", { "0" => EMOJI, "e" => EMOJI, "\u0301" => EMOJI })])
    with_harfbuzz(available) { assert_equal [LETTER_A], drawn("e\u0301") }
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

  test "imitates a style with the regular face when the face of that style lacks a character" do
    main = write_font("main", { "0" => LETTER_A, "x" => EMOJI })
    styled = write_font("styled", { "0" => TEXT })
    collection(main:, bold: styled, fallbacks: [write_font("other", { "x" => LETTER_A })])
    assert_equal [TEXT], drawn("0", 1)
    assert_equal [SOLID_BOLD], drawn("x", 1)
    assert_equal [SOLID_BOLD], drawn("x", 3)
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

  # Joins "=>" to an arrow, as a font with ligatures does.
  class Arrows < Font::Collection
    def open_face(source)
      super&.tap do |face|
        face.define_singleton_method(:shape) do |text|
          text.sub("=>", "⇒").each_char.with_index.map do |char, cluster|
            Obentou::Native::HarfBuzz::Shaped.new(index: glyph_index(char.ord), cluster:, advance: 512, offset_x: 0,
                                                  offset_y: 0)
          end
        end
      end
    end
  end

  test "a character that the font does not have is not a box in a ligature" do
    main = write_font("main", { "0" => EMOJI, "=" => TEXT, ">" => TEXT, "⇒" => LETTER_A })
    collection(main:, fallbacks: [write_font("other", { "~" => MARK })], type: Arrows)
    assert_equal 1, @fonts.ligature("=>", 0).size
    assert_nil @fonts.ligature("~=>", 0)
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

# Some fonts have empty glyphs for characters that they do not really have.
class EmptyGlyphTest < Test::Unit::TestCase
  include BitmapFonts

  test "takes a character that a font has only as an empty glyph from the next font that draws it" do
    main = write_font("main", { "0" => LETTER_A, "ゝ" => [] })
    fallbacks = [write_font("empty", { "0" => EMOJI, "ゝ" => [], "ゕ" => [] }),
                 write_font("other", { "0" => EMOJI, "ゝ" => TEXT, "ゕ" => LETTER_A })]
    collection(main:, fallbacks:)
    assert_equal [TEXT], drawn("ゝ")
    assert_equal [LETTER_A], drawn("ゕ")
    assert_not_empty drawn("ゝ", 1), "every variant"
  end

  test "takes a character that is empty in the face of a style from the regular one" do
    collection(main: write_font("main", { "0" => LETTER_A, "x" => TEXT }),
               italic: write_font("italic", { "0" => LETTER_A, "x" => [] }),
               fallbacks: [write_font("other", { "x" => EMOJI })])
    @fonts.define_singleton_method(:imitation) { |*| {} }
    assert_equal [TEXT], drawn("x", 2)
  end

  data("space" => " ", "wide space" => "\u3000", "joiner" => "\u200D", "braille" => "\u2800", "filler" => "\u3164",
       "control" => "\u0085", "unassigned" => "\u0378")
  test "a character that is blank by itself stays blank" do |char|
    collection(main: write_font("main", { "0" => LETTER_A, char => [] }),
               fallbacks: [write_font("other", { "0" => EMOJI, char => TEXT })])
    assert_empty drawn(char)
    assert_equal 1, @fonts.instance_variable_get(:@faces).size, "opens no other font"
  end

  test "a character that every font has empty stays empty" do
    collection(main: write_font("main", { "0" => LETTER_A, "x" => [] }),
               fallbacks: [write_font("other", { "0" => EMOJI, "x" => [] })])
    assert_empty drawn("x")
  end

  test "renders a character of the main font once" do
    collection(main: write_font("main", { "0" => LETTER_A, "x" => TEXT }))
    assert_equal(1, calls_of(:render_glyph) { @fonts.glyphs("x".ord, 0) })
  end

  data(HARFBUZZ)
  test "takes a character with marks from another font when its own glyph is empty" do |available|
    main = write_font("main", { "0" => LETTER_A, "a" => [], "\u20D0" => MARK })
    collection(main:, fallbacks: [write_font("letter", { "0" => EMOJI, "a" => LETTER_A }),
                                  write_font("all", { "0" => EMOJI, "a" => TEXT, "\u20D0" => MARK })])
    with_harfbuzz(available) { assert_equal [TEXT, MARK], drawn("a\u20D0") }
  end
end
