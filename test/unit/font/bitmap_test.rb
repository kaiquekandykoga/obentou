# frozen_string_literal: true

require "test_helper"

class BitmapTest < Test::Unit::TestCase
  Bitmap = Obentou::Font::Bitmap

  test "averages pixels when it shrinks" do
    bitmap = Bitmap.new(width: 2, height: 2, left: 0, top: 2, pixels: [0, 100, 100, 200].pack("C*"), color: false)
    small = bitmap.fit(1, 1)
    assert_equal [1, 1, [100]], [small.width, small.height, small.pixels.bytes]
  end

  test "keeps the proportions of color bitmaps" do
    bitmap = Bitmap.new(width: 4, height: 2, left: 0, top: 2, pixels: [1, 2, 3, 4].pack("C*") * 8, color: true)
    small = bitmap.fit(2, 2)
    assert_equal [2, 1, [1, 2, 3, 4] * 2], [small.width, small.height, small.pixels.bytes]
  end

  test "does not touch a bitmap that already fits" do
    bitmap = Bitmap.new(width: 1, height: 1, left: 0, top: 1, pixels: "x", color: false)
    assert_same bitmap, bitmap.fit(2, 2)
  end
end
