# frozen_string_literal: true

require "test_helper"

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
      break if @fonts.generation > generation
    end
    omit("the fonts here do not fill the atlas") if @fonts.generation == generation
    assert_not_empty @fonts.glyphs("a".ord, 0)
  end

  test "reports a font that does not exist" do
    omit("fontconfig always finds a substitute") unless Obentou::Platform.macos?
    assert_raise(Obentou::Font::NotFound) { Obentou::Font::Collection.new(size: 28, family: "No Such Font") }
  end
end
