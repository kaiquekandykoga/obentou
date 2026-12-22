# frozen_string_literal: true

require "test_helper"

class ColorTest < Test::Unit::TestCase
  data(
    "long hex" => ["#1a2b3c", 0x1a2b3c],
    "short hex" => ["#abc", 0xaabbcc],
    "9 digits" => ["#fff000808", 0xff0080],
    "12 digits" => ["#ffff00008080", 0xff0080],
    "x11" => ["rgb:12/34/56", 0x123456],
    "x11 16 bit" => ["rgb:1212/3434/5656", 0x123456],
    "integer" => [0x010203, 0x010203]
  )
  test "parses color specifications" do |(spec, expected)|
    assert_equal expected, Obentou::Color.parse(spec)
  end

  test "rejects an unknown specification" do
    assert_raise(ArgumentError) { Obentou::Color.parse("blurple") }
    assert_nil Obentou::Color.try_parse("blurple")
    [0, 1, 2, 4, 5, 7, 8, 10, 11, 13, 15].each { |size| assert_nil Obentou::Color.try_parse("##{"a" * size}") }
  end

  test "formats a color for an OSC reply" do
    assert_equal "rgb:1212/abab/ffff", Obentou::Color.to_x11(0x12abff)
  end
end

class PaletteTest < Test::Unit::TestCase
  setup { @palette = Obentou::Palette.new }

  test "computes the xterm color cube and gray ramp" do
    assert_equal 0x000000, @palette[16]
    assert_equal 0x5f87af, @palette[67]
    assert_equal 0xffffff, @palette[231]
    assert_equal 0x080808, @palette[232]
    assert_equal 0xeeeeee, @palette[255]
  end

  test "resolves default, indexed and direct colors" do
    assert_equal 0x123456, @palette.resolve(nil, 0x123456)
    assert_equal @palette[1], @palette.resolve(1, 0)
    assert_equal 0xabcdef, @palette.resolve(Obentou::Color.direct(0xab, 0xcd, 0xef), 0)
  end

  test "restores a color that a program changed" do
    original = @palette[1]
    @palette[1] = 0x111111
    @palette.reset(1)
    assert_equal original, @palette[1]
  end

  test "bumps its version on every change so that cached rows are redrawn" do
    versions = [@palette.version]
    @palette[3] = 1
    versions << @palette.version
    @palette.background = 0x222222
    versions << @palette.version
    assert_equal versions.uniq, versions
  end

  test "uses the light theme by default" do
    assert_equal Obentou::Theme.fetch(:light), @palette.theme
  end

  test "loads a theme" do
    @palette.apply(Obentou::Theme.fetch(:gruvbox))
    assert_equal Obentou::Theme.fetch(:gruvbox).background, @palette.background
  end
end
