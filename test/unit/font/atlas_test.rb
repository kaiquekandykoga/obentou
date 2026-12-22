# frozen_string_literal: true

require "test_helper"

class AtlasTest < Test::Unit::TestCase
  setup { @atlas = Obentou::Font::Atlas.new(size: 16, channels: 1) }

  test "packs bitmaps without overlaps" do
    spots = Array.new(4) { @atlas.add(6, 6, "x" * 36) }
    assert_equal 4, spots.uniq.size
    assert_true(spots.combination(2).all? { |(ax, ay), (bx, by)| (ax - bx).abs >= 6 || (ay - by).abs >= 6 })
    assert_nil @atlas.add(6, 6, "x" * 36)
  end

  test "hands over each upload once" do
    x, y = @atlas.add(2, 1, "ab")
    assert_equal [[x, y, 2, 1, "ab"]], @atlas.take_uploads
    assert_empty @atlas.take_uploads
  end

  test "starts over when it is cleared" do
    4.times { @atlas.add(6, 6, "x" * 36) }
    @atlas.clear
    assert_not_nil @atlas.add(6, 6, "x" * 36)
  end

  test "keeps the room that is left when a bitmap does not fit" do
    @atlas.add(6, 14, "x" * 84)
    assert_nil @atlas.add(12, 6, "x" * 72)
    assert_nil @atlas.add(17, 1, "x" * 17)
    assert_equal [7, 0], @atlas.add(6, 6, "x" * 36)
  end
end
