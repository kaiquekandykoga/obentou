# frozen_string_literal: true

require "test_helper"

class ThemeTest < Test::Unit::TestCase
  READABLE_CONTRAST = 4.5 # WCAG AA for normal text

  # White (7) and bright white (15) are left out: they are light on purpose,
  # as programs use them for backgrounds.
  TEXT_COLORS = [*0..6, *8..14].freeze

  test "uses a light theme with a white background by default" do
    assert_equal Obentou::Theme.fetch(:light), Obentou::Theme.default
    assert_equal 0xffffff, Obentou::Theme.default.background
  end

  data("foreground" => :foreground, **TEXT_COLORS.to_h { |index| ["ansi #{index}", index] })
  test "keeps the text of the light theme readable" do |name|
    theme = Obentou::Theme.fetch(:light)
    color = name == :foreground ? theme.foreground : theme.ansi[name]
    ratio = contrast(color, theme.background)
    assert_operator ratio, :>=, READABLE_CONTRAST, format("%<name>s (#%<color>06x) is too light", name:, color:)
  end

  data(Obentou::Theme.names.to_h { |name| [name.to_s, name] })
  test "has 16 ANSI colors" do |name|
    assert_equal 16, Obentou::Theme.fetch(name).ansi.size
  end

  data(light: false, obentou: true, solarized_dark: true, gruvbox: true)
  test "knows whether it is dark" do |expected|
    assert_equal expected, Obentou::Theme.fetch(data_label).dark?
  end

  test "finds a theme by a symbol or a string" do
    assert_same Obentou::Theme.fetch(:gruvbox), Obentou::Theme.fetch("gruvbox")
  end

  data("a symbol" => [:nope, "nope"], "text" => %w[nope nope], "a number" => [5, "5"], "nothing" => [nil, "nil"],
       "bytes" => ["\xFF", "\xFF"])
  test "names the themes when it does not know one" do |(name, shown)|
    error = assert_raise(ArgumentError) { Obentou::Theme.fetch(name) }
    assert_equal "unknown theme: #{shown} (known: obentou, light, solarized_dark, gruvbox)", error.message
  end

  private

  # The WCAG contrast ratio of two colors, from 1 to 21.
  def contrast(one, other)
    darker, lighter = [luminance(one), luminance(other)].sort
    (lighter + 0.05) / (darker + 0.05)
  end

  def luminance(color)
    red, green, blue = [16, 8, 0].map { |shift| linear(((color >> shift) & 0xff) / 255.0) }
    (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
  end

  def linear(channel)
    channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055)**2.4
  end
end
