# frozen_string_literal: true

require "test_helper"

class DecoderTest < Test::Unit::TestCase
  Graphics = Obentou::Graphics

  setup do
    @before = Graphics::Decoder.fallback
    @calls = 0
    @picture = Graphics::Image.new(width: 1, height: 1, channels: 3, pixels: "abc")
    answer { @picture }
  end

  teardown { Graphics::Decoder.fallback = @before }

  def answer
    Graphics::Decoder.fallback = lambda do |_|
      @calls += 1
      yield
    end
  end

  def png(width, height, depth: 8, color: 6, rows: "", before: "")
    header = [width, height, depth, color, 0, 0, 0].pack("NNC5")
    Graphics::Png::SIGNATURE + before + Graphics::Png.chunk("IHDR", header) +
      Graphics::Png.chunk("IDAT", Zlib.deflate(rows)) + Graphics::Png.chunk("IEND", "")
  end

  # Without a filter, Ruby decodes this many pixels quickly.
  def large = png(1024, 1100, rows: "\0#{"abcd" * 1024}" * 1100)

  data("many bytes" => [2000, 2000, 8, 6], "deep" => [1000, 1000, 16, 6], "many pixels" => [4000, 4000, 1, 0])
  test "gives a large PNG to the fallback" do |(width, height, depth, color)|
    assert_same @picture, Graphics::Decoder.decode(png(width, height, depth:, color:))
    assert_equal 1, @calls
  end

  test "decodes a small PNG without the fallback" do
    image = Graphics::Decoder.decode(png(2, 1, rows: "\0abcdefgh"))
    assert_equal ["abcdefgh", 0], [image.pixels, @calls]
  end

  data("too wide" => [16_385, 1], "too high" => [1, 16_385], "too many pixels" => [16_384, 4097])
  test "never gives a picture that is too large to the fallback" do |(width, height)|
    assert_raise(Graphics::DecodeError) { Graphics::Decoder.decode(png(width, height)) }
    assert_equal 0, @calls
  end

  test "does not give a file without a header at its start to the fallback" do
    file = png(4000, 4000, before: Graphics::Png.chunk("tEXt", "a"))
    assert_raise(Graphics::DecodeError) { Graphics::Decoder.decode(file) }
    assert_raise(Graphics::DecodeError) { Graphics::Decoder.decode(file.byteslice(0, 30)) }
    assert_raise(Graphics::DecodeError) { Graphics::Decoder.decode(png(4000, 4000).byteslice(0, 20)) }
    assert_equal 0, @calls
  end

  test "decodes a large PNG in Ruby when the fallback cannot" do
    [-> {}, -> { raise Graphics::DecodeError, "damaged" }].each do |failure|
      answer(&failure)
      assert_equal "abcd" * 1024 * 1100, Graphics::Decoder.decode(large).pixels
    end
    assert_equal 2, @calls
    Graphics::Decoder.fallback = nil
    assert_equal 1100, Graphics::Decoder.decode(large).height
  end
end
