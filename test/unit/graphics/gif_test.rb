# frozen_string_literal: true

require "test_helper"

class GifTest < Test::Unit::TestCase
  Gif = Obentou::Graphics::Gif

  RED = [255, 0, 0, 255].freeze
  BLUE = [0, 0, 255, 255].freeze
  CLEAR = [0, 0, 0, 0].freeze

  # Packs codes with a clear code before each one, so that they stay 3 bits wide.
  def lzw(indexes)
    codes = indexes.flat_map { |index| [4, index] } + [5]
    bits = codes.map { |code| format("%03b", code).reverse }.join
    data = [bits].pack("b*")
    [2, data.bytesize].pack("CC") + data + "\0".b
  end

  def frame(indexes, x: 0, y: 0, width: 2, height: 2, delay: 5, disposal: 0, transparent: nil, flags: 0)
    control = [0x21, 0xF9, 4, (disposal << 2) | (transparent ? 1 : 0), delay, transparent || 0, 0].pack("CCCCvCC")
    control + [0x2C, x, y, width, height, flags].pack("CvvvvC") + lzw(indexes)
  end

  def gif(*frames)
    colors = [255, 0, 0, 0, 0, 255, 0, 255, 0, 9, 9, 9].pack("C*")
    ["GIF89a", [2, 2, 0b10000001, 0, 0].pack("vvCCC"), colors, *frames, ";"].join.b
  end

  def pixels(frame) = frame.pixels.bytes.each_slice(4).to_a

  test "decodes a still image" do
    image = Gif.decode(gif(frame([0, 1, 1, 0])))
    assert_equal [2, 2, 4], [image.width, image.height, image.channels]
    assert_equal [RED, BLUE, BLUE, RED], pixels(image.frames[0])
    assert_false image.animated?
  end

  test "composes animation frames" do
    image = Gif.decode(gif(frame([0, 0, 0, 0]), frame([1], x: 1, y: 1, width: 1, height: 1, delay: 20)))
    assert_true image.animated?
    assert_equal [50, 200], image.frames.map(&:delay)
    assert_equal [RED, RED, RED, BLUE], pixels(image.frames[1])
  end

  test "honours transparency and disposal" do
    image = Gif.decode(gif(frame([0, 0, 0, 0], disposal: 2), frame([1, 3, 3, 3], transparent: 3)))
    assert_equal [BLUE, CLEAR, CLEAR, CLEAR], pixels(image.frames[1])
  end

  test "decodes codes that grow" do
    # The code 6 stands for "00" and is used before the decoder has seen it.
    bits = [4, 0, 6, 0, 5].map { |code| format("%03b", code).reverse }.join
    data = [bits].pack("b*")
    body = [2, data.bytesize].pack("CC") + data + "\0".b
    image = Gif.decode(gif([0x2C, 0, 0, 2, 2, 0].pack("CvvvvC") + body))
    assert_equal [RED] * 4, pixels(image.frames[0])
  end

  test "rejects damaged files" do
    assert_raise(Obentou::Graphics::DecodeError) { Gif.decode("GIF89a") }
    assert_raise(Obentou::Graphics::DecodeError) { Gif.decode(gif) }
  end
end
