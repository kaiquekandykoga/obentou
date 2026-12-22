# frozen_string_literal: true

require "test_helper"

class LocatorTest < Test::Unit::TestCase
  # Knows its files without looking at the disk.
  class FakeLocator < Obentou::Font::Locator
    def initialize(*files)
      super(platform: :macos)
      @font_files = files
    end
  end

  test "does not confuse the weights of a fallback font" do
    locator = FakeLocator.new("/f/ヒラギノ角ゴシック W0.ttc".unicode_normalize(:nfd),
                              "/f/ヒラギノ角ゴシック W3.ttc".unicode_normalize(:nfd))
    assert_equal(["W3.ttc"], locator.fallbacks.map { |source| source.path[-6..] })
  end

  # Answers like fontconfig and counts the questions, since each is a process.
  class FakeFontconfig < Obentou::Font::Locator
    attr_reader :calls

    def fontconfig(*arguments)
      @calls = @calls.to_i + 1
      arguments.include?("-s") ? [Obentou::Font::Source.new(path: "/f/a.ttf", index: 0)] : []
    end
  end

  test "asks fontconfig only once for the fallback fonts" do
    locator = FakeFontconfig.new(platform: :linux)
    fallbacks = Array.new(3) { locator.fallbacks }
    assert_equal([["/f/a.ttf"]] * 3, fallbacks.map { |sources| sources.map(&:path) })
    assert_equal 1, locator.calls
  end

  test "prefers the plain file of a fallback font" do
    locator = FakeLocator.new("/f/Apple Braille Outline 6 Dot.ttf", "/f/Apple Braille.ttf")
    assert_equal(["/f/Apple Braille.ttf"], locator.fallbacks.map(&:path))
  end
end
