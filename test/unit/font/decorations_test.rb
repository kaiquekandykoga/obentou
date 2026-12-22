# frozen_string_literal: true

require "test_helper"

class DecorationsTest < Test::Unit::TestCase
  # The first row of a decoration, as "#" for a pixel and "." for a gap.
  def row(name, width, thickness)
    pixels = Obentou::Font::Decorations.new(width, thickness).draw(name).pixels
    pixels[0, width].bytes.map { |value| value.zero? ? "." : "#" }.join
  end

  data("odd" => [9, 1], "thick" => [17, 2], "even" => [8, 1], "narrow" => [2, 1], "short rest" => [15, 2])
  test "a dotted underline starts with a dot and ends with a gap" do |(width, thickness)|
    assert_match(/\A#.*\.\z/, row(:dotted, width, thickness))
  end

  test "a dotted underline has no seam between cells" do
    (1..4).each do |thickness|
      ((thickness * 2)..40).each do |width|
        runs = (row(:dotted, width, thickness) * 3).chars.chunk_while { |a, b| a == b }.map(&:size)
        assert_operator runs.max, :<=, thickness * 2, "width #{width}, thickness #{thickness}"
      end
    end
  end

  test "a dotted underline has square dots when they fit exactly" do
    assert_equal "##..##..", row(:dotted, 8, 2)
  end

  test "every underline is visible in a narrow cell" do
    (1..5).each do |width|
      %i[dotted dashed].each { |name| assert_include row(name, width, 1), "#", "#{name}, width #{width}" }
    end
  end

  test "a dashed underline has a gap in the middle" do
    assert_equal "##....##", row(:dashed, 8, 1)
  end
end
