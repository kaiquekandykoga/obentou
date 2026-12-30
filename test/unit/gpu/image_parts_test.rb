# frozen_string_literal: true

require "test_helper"

class ImagePartsTest < Test::Unit::TestCase
  setup do
    @image = image
  end

  def image = Obentou::Graphics::Image.new(width: 80, height: 40, channels: 3, pixels: "")

  # A part of the image, which has 10 by 20 pixels for each cell and begins in the cell 2, 5.
  def part(x, y, width, height, **)
    Obentou::Graphics::Placement.new(image: @image, col: 2 + (x / 10), row: 5 + (y / 20), width: width.fdiv(10),
                                     height: height.fdiv(20), source: [x, y, width, height], z: -1, **)
  end

  def bounds(*parts) = Obentou::Gpu::ImageParts.bounds(parts)

  test "parts that lie as in the whole image know how far all of them reach" do
    parts = [part(20, 0, 30, 20), part(0, 20, 20, 20), part(60, 20, 10, 20)]
    found = bounds(*parts)
    assert_equal([[0, 0, 70, 40]] * 3, parts.map { |part| found[part] })
  end

  test "the same part in two places is not one image" do
    assert_empty bounds(part(20, 0, 30, 20), part(0, 20, 20, 20, col: 9))
    assert_empty bounds(part(20, 0, 30, 20), part(0, 20, 20, 20, row: 9))
  end

  test "parts of different sizes, layers or images do not belong together" do
    first = part(0, 0, 40, 40)
    assert_empty bounds(first, part(40, 0, 40, 40, width: 8))
    assert_empty bounds(first, part(40, 0, 40, 40, height: 1))
    assert_empty bounds(first, part(40, 0, 40, 40, z: 1))
    assert_empty bounds(first, part(40, 0, 40, 40, image: image))
  end

  test "a single part, a whole image and erasable ones are left alone" do
    whole = part(0, 0, 80, 40, source: nil)
    assert_empty bounds(part(0, 0, 40, 40), whole, whole.dup)
    assert_empty bounds(part(0, 0, 40, 40, erasable: true), part(40, 0, 40, 40, erasable: true))
  end

  test "knows parts whose sizes are no whole numbers" do
    third = 80 / 3.0
    parts = Array.new(3) do |index|
      part(0, 0, third, 40, col: 2, inset_x: index * third / 10, source: [index * third, 0, third, 40])
    end
    x, y, width, height = bounds(*parts)[parts[1]]
    assert_equal [0, 0, 40], [x, y, height]
    assert_in_delta 80, width, 1e-9
  end
end
