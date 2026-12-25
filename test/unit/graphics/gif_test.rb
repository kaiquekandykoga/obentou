# frozen_string_literal: true

require "test_helper"
require "objspace"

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

  test "a graphic control before text does not belong to the next frame" do
    control = [0x21, 0xF9, 4, 1, 50, 0, 0].pack("CCCCvCC")
    text = "!\x01\x0C#{"\0" * 12}\1a\0".b
    image = Gif.decode(gif(control, text, frame([0, 0, 0, 0]).byteslice(8..), frame([1, 1, 1, 1])))
    assert_equal [RED] * 4, pixels(image.frames[0])
    assert_equal 100, image.frames[0].delay
  end

  # In browsers, too: some encoders write 4 for 3.
  data("3" => 3, "4" => 4)
  test "restores what was under a frame" do |disposal|
    image = Gif.decode(gif(frame([0, 0, 0, 0]), frame([1, 1, 1, 1], disposal:), frame([1], width: 1, height: 1)))
    assert_equal [BLUE, RED, RED, RED], pixels(image.frames[2])
  end

  test "shows the part of the only frame that is there" do
    file = gif(frame([0, 1, 1, 0]))
    # Without the end of the file and of the frame, and the codes for the last two pixels.
    image = Gif.decode(file.byteslice(0, file.bytesize - 4))
    assert_equal [RED, BLUE, CLEAR, CLEAR], pixels(image.frames[0])
    assert_raise(Obentou::Graphics::DecodeError) { Gif.decode(file.byteslice(0, file.bytesize - 7)) }
  end

  data("width" => [1, 2], "height" => [2, 1], "both" => [1, 1])
  test "takes the size of the first frame when the screen is smaller" do |(width, height)|
    image = Gif.decode(gif(frame([0, 1, 1, 0]), width:, height:))
    assert_equal [2, 2], [image.width, image.height]
    assert_equal [RED, BLUE, BLUE, RED], pixels(image.frames[0])
  end

  # Little data can stand for very many pixels, even when most are not shown.
  test "counts the pixels of frames that are outside of the picture" do
    huge = frame([1], width: 16_384, height: 4096)
    image = Gif.decode(gif(frame([0, 0, 0, 0]), huge, huge))
    assert_equal 1, image.frames.size
  end

  # Frames of one pixel cost time as well, and few bytes.
  test "shows the first frames of an animation with too many" do
    limit = Gif::FRAME_LIMIT
    small = frame([0], width: 1, height: 1).byteslice(8..)
    [limit - 1, limit, limit + 1].each do |count|
      image = Gif.decode(gif(small * count, width: 1, height: 1))
      assert_equal [count, limit].min, image.frames.size
    end
  end

  # The code 7 is not in the table yet, and 6 would be the next one.
  test "shows the part before a code that cannot be there" do
    data = [[4, 0, 7, 1, 5].map { |code| format("%03b", code).reverse }.join].pack("b*")
    file = gif([0x2C, 0, 0, 2, 2, 0].pack("CvvvvC") + [2, data.bytesize].pack("CC") + data + "\0".b)
    assert_equal [RED, CLEAR, CLEAR, CLEAR], pixels(Gif.decode(file).frames[0])
  end

  data("opaque" => nil, "transparent" => 1)
  test "draws whole rows over the frame before" do |transparent|
    below = Array.new(60 * 3) { |index| index % 3 }
    above = Array.new(40 * 2) { |index| index % 2 }
    image = Gif.decode(gif(frame(below, width: 60, height: 3),
                           frame(above, x: 10, y: 1, width: 40, height: 2, transparent:), width: 60, height: 3))
    shown = below.dup
    above.each_with_index do |color, index|
      shown[((1 + (index / 40)) * 60) + 10 + (index % 40)] = color unless color == transparent
    end
    assert_equal(shown.map { |color| [RED, BLUE, [0, 255, 0, 255]][color] }, pixels(image.frames[1]))
  end

  test "reads many clear codes quickly" do
    data = [format("%09b", 256).reverse * 200_000].pack("b*")
    blocks = data.scan(/.{1,255}/mn).map { |block| [block.bytesize].pack("C") + block }.join
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Gif.decode(gif([0x2C, 0, 0, 2, 2, 0].pack("CvvvvC") + "\x08".b + blocks + "\0".b))
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1
  end

  # A few bytes can ask for the largest picture, and a Ruby array of its
  # pixels is several times as large as the picture.
  test "keeps the pixels of a large picture out of Ruby arrays" do
    file = gif(frame([0], width: 1, height: 1), width: 4096, height: 1024)
    GC.disable
    before = ObjectSpace.memsize_of_all(Array)
    Gif.decode(file)
    assert_operator ObjectSpace.memsize_of_all(Array) - before, :<, 1024 * 1024
  ensure
    GC.enable
  end

  test "rejects damaged files" do
    assert_raise(Obentou::Graphics::DecodeError) { Gif.decode("GIF89a") }
    assert_raise(Obentou::Graphics::DecodeError) { Gif.decode(gif) }
  end
end
