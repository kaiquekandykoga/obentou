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

  def gif(*frames, width: 2, height: 2)
    colors = [255, 0, 0, 0, 0, 255, 0, 255, 0, 9, 9, 9].pack("C*")
    ["GIF89a", [width, height, 0b10000001, 0, 0].pack("vvCCC"), colors, *frames, ";"].join.b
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

  def application(name, *blocks)
    ["!\xFF".b, *[name, *blocks].map { |block| [block.bytesize].pack("C") + block }, "\0"].join
  end

  def plays(*extensions)
    Gif.decode(gif(*extensions, frame([0, 0, 0, 0]), frame([1, 1, 1, 1]))).plays
  end

  test "plays an animation once unless the file says more" do
    assert_equal 1, plays
    assert_equal 1, plays(application("XMP DataXMP", "\1\5\0"))
  end

  data("NETSCAPE2.0" => "NETSCAPE2.0", "ANIMEXTS1.0" => "ANIMEXTS1.0")
  test "reads how often an animation repeats" do |name|
    assert_nil plays(application(name, "\1\0\0"))
    assert_equal 2, plays(application(name, "\1\1\0"))
    assert_equal 0x0104, plays(application(name, "\1\3\1"))
  end

  test "finds the repetitions behind another block" do
    assert_equal 4, plays(application("NETSCAPE2.0", "\2\0\0\1\0", "\1\3\0"))
  end

  data("no block" => [], "empty data" => ["\1"], "short data" => ["\1\0"], "other block" => ["\2\0\0\0\0"])
  test "ignores a damaged repetition" do |blocks|
    assert_equal 1, plays(application("NETSCAPE2.0", *blocks))
  end

  test "ignores an application extension without a name or an end" do
    assert_equal 1, plays("!\xFF\0".b)
    file = gif(frame([0, 0, 0, 0]), frame([1, 1, 1, 1])).chop + application("NETSCAPE2.0", "\1\0\0").byteslice(0, 16)
    image = Gif.decode(file)
    assert_equal [2, 1], [image.frames.size, image.plays]
  end

  data("both" => [0, 0], "width" => [0, 9], "height" => [9, 0])
  test "takes the size of the first frame when the screen has none" do |(width, height)|
    frames = [frame([0, 1, 1, 0, 0, 0], x: 5, y: 7, width: 3), frame([1], width: 1, height: 1)]
    image = Gif.decode(gif(*frames, width:, height:))
    assert_equal [3, 2], [image.width, image.height]
    assert_equal [RED, BLUE, BLUE, RED, RED, RED], pixels(image.frames[0])
    assert_equal [BLUE, BLUE, BLUE, RED, RED, RED], pixels(image.frames[1])
  end

  data("nothing" => [0, 2], "too much" => [16_385, 1])
  test "checks the size of the first frame when the screen has none" do |(width, height)|
    file = gif(frame([0], width:, height:), width: 0, height: 0)
    error = assert_raise(Obentou::Graphics::DecodeError) { Gif.decode(file) }
    assert_match(/unsupported image size: #{width}x#{height}/, error.message)
  end

  data("one" => 1, "many" => 200_000)
  test "skips stray zero bytes between blocks" do |count|
    stray = "\0".b * count
    image = Gif.decode(gif(stray, frame([0, 0, 0, 0]), stray, application("NETSCAPE2.0", "\1\0\0"), stray,
                           frame([1, 1, 1, 1]), stray))
    assert_equal [2, nil], [image.frames.size, image.plays]
  end

  test "rejects damaged files" do
    assert_raise(Obentou::Graphics::DecodeError) { Gif.decode("GIF89a") }
    assert_raise(Obentou::Graphics::DecodeError) { Gif.decode(gif) }
  end
end
