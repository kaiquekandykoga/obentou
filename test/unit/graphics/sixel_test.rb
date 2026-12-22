# frozen_string_literal: true

require "test_helper"

class SixelTest < Test::Unit::TestCase
  RED = [255, 0, 0, 255].freeze
  CLEAR = [0, 0, 0, 0].freeze

  def decode(data, params = "0;1")
    Obentou::Graphics::Sixel.decode(params, data)
  end

  def pixel(image, x, y) = image.pixels.byteslice(((y * image.width) + x) * 4, 4).bytes

  test "draws columns of six pixels" do
    image = decode("#1;2;100;0;0#1~@")
    assert_equal [2, 6], [image.width, image.height]
    assert_equal RED, pixel(image, 0, 5)
    assert_equal RED, pixel(image, 1, 0)
    assert_equal CLEAR, pixel(image, 1, 1)
  end

  test "repeats, returns and starts new bands" do
    image = decode("#1;2;100;0;0!5~$#2;2;0;0;100@-~")
    assert_equal [5, 12], [image.width, image.height]
    assert_equal [0, 0, 255, 255], pixel(image, 0, 0)
    assert_equal RED, pixel(image, 4, 0)
    assert_equal [0, 0, 255, 255], pixel(image, 0, 11)
  end

  test "crops to the raster attributes" do
    assert_equal 4, decode("\"1;1;3;4~~~").height
  end

  test "reads HLS colors" do
    assert_equal RED, pixel(decode("#1;1;120;50;100#1~"), 0, 0)
  end

  test "fills the background unless it is transparent" do
    assert_equal [0, 0, 0, 255], pixel(decode("\"1;1;1;2#1;2;100;0;0@", "0;0"), 0, 1)
  end

  test "limits its size" do
    assert_operator decode("!99999999~").width, :<=, Obentou::Graphics::MAX_SIDE
    assert_nil decode("")
  end
end
