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
    "x11 in capitals" => ["RGB:12/AB/cd", 0x12abcd],
    "x11 16 bit in the middle" => ["rgb:8000/7fff/ff00", 0x807fff],
    "x11 12 bit in the middle" => ["rgb:800/7ff/001", 0x807f00],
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

  data("float" => 1.5, "whole float" => 1.0, "negative" => -1, "too high" => 0x1000000, "nil" => nil, "symbol" => :red)
  test "rejects a value that is not a color" do |value|
    assert_nil Obentou::Color.try_parse(value)
  end

  data("white" => 0xFFFFFF, "black" => 0, "green" => 0x00FF00, "gray" => 0xBEBEBE, "grey" => 0xBEBEBE,
       "purple" => 0xA020F0, "brown" => 0xA52A2A, "pink" => 0xFFC0CB, "DarkGreen" => 0x006400,
       "Light Blue" => 0xADD8E6, "navajo white" => 0xFFDEAD, "NavajoWhite4" => 0x8B795E, "SteelBlue3" => 0x4F94CD,
       "ghost white" => 0xF8F8FF, "GhostWhite" => 0xF8F8FF, "DarkSlateGray" => 0x2F4F4F, "dark slate grey" => 0x2F4F4F,
       "rebecca purple" => 0x663399, "web green" => 0x008000, "gray0" => 0, "grey1" => 0x030303, "gray50" => 0x7F7F7F,
       "grey99" => 0xFCFCFC, "gray100" => 0xFFFFFF)
  test "knows the X11 color" do |expected|
    assert_equal expected, Obentou::Color.parse(data_label)
  end

  data("too light a gray" => "gray101", "a leading zero" => "gray050", "a shade that does not exist" => "snow5",
       "only a digit" => "1", "nothing" => "")
  test "does not know" do |name|
    assert_nil Obentou::Color.try_parse(name)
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

  # -- Reverse video -------------------------------------------------------

  def defaults = [@palette.foreground, @palette.background]

  test "reverse video swaps the default colors and nothing else" do
    others = -> { [@palette.cursor, @palette.selection, *(0..255).map { |index| @palette[index] }] }
    normal = defaults
    before = others.call
    @palette.reversed = true
    assert_equal normal.reverse, defaults
    assert_equal before, others.call
    @palette.reversed = false
    assert_equal normal, defaults
  end

  test "bumps its version only when reverse video changes" do
    before = @palette.version
    changes = [false, true, true, false, false].map do |reversed|
      @palette.reversed = reversed
      @palette.version - before
    end
    assert_equal [0, 1, 1, 2, 2], changes
  end

  test "sets the color that is shown under its name in reverse video" do
    @palette.reversed = true
    @palette.foreground = 0x111111
    @palette.background = 0x222222
    assert_equal [0x111111, 0x222222], defaults
    @palette.reversed = false
    assert_equal [0x222222, 0x111111], defaults
  end

  test "resets the color that is shown under its name in reverse video" do
    @palette.foreground = 0x111111
    @palette.background = 0x222222
    @palette.reversed = true
    @palette.reset(:foreground)
    assert_equal [@palette.theme.background, 0x111111], defaults
    @palette.reset(:background)
    assert_equal [@palette.theme.background, @palette.theme.foreground], defaults
  end

  test "another theme stays reversed" do
    @palette.reversed = true
    theme = Obentou::Theme.fetch(:gruvbox)
    @palette.apply(theme)
    assert_equal [theme.background, theme.foreground], defaults
    @palette.reversed = false
    assert_equal [theme.foreground, theme.background], defaults
  end

  test "uses the light theme by default" do
    assert_equal Obentou::Theme.fetch(:light), @palette.theme
  end

  test "loads a theme" do
    @palette.apply(Obentou::Theme.fetch(:gruvbox))
    assert_equal Obentou::Theme.fetch(:gruvbox).background, @palette.background
  end
end
