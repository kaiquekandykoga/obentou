# frozen_string_literal: true

require "test_helper"

class PngTest < Test::Unit::TestCase
  Png = Obentou::Graphics::Png

  # Encodes scanlines that already carry their filter byte.
  def encode(width, height, scanlines, depth: 8, color: 6, interlace: 0, extra: "")
    header = [width, height, depth, color, 0, 0, interlace].pack("NNC5")
    Png::SIGNATURE + Png.chunk("IHDR", header) + extra +
      Png.chunk("IDAT", Zlib.deflate(scanlines)) + Png.chunk("IEND", "")
  end

  test "round trips RGBA and RGB pixels" do
    rgba = Random.new(1).bytes(5 * 3 * 4)
    image = Png.decode(Png.encode(5, 3, rgba))
    assert_equal [5, 3, 4, rgba], [image.width, image.height, image.channels, image.pixels]

    rgb = Random.new(2).bytes(5 * 3 * 3)
    image = Png.decode(Png.encode(5, 3, rgb, channels: 3))
    assert_equal [3, rgb], [image.channels, image.pixels]
  end

  test "undoes every scanline filter" do
    rows = [[10, 20, 30, 40, 50, 60], [11, 22, 33, 44, 55, 66], [1, 2, 3, 4, 5, 6],
            [200, 100, 50, 25, 12, 6], [9, 8, 7, 6, 5, 4]]
    previous = [0] * 6
    filtered = rows.each_with_index.map do |row, filter|
      bytes = row.each_with_index.map do |value, index|
        left = index >= 3 ? row[index - 3] : 0
        up = previous[index]
        corner = index >= 3 ? previous[index - 3] : 0
        (value - predict(filter, left, up, corner)) & 0xFF
      end
      previous = row
      [filter, *bytes]
    end
    image = Png.decode(encode(2, 5, filtered.flatten.pack("C*"), color: 2))
    assert_equal rows.flatten, image.pixels.bytes
  end

  def predict(filter, left, up, corner)
    case filter
    when 0 then 0
    when 1 then left
    when 2 then up
    when 3 then (left + up) / 2
    when 4 then [left, up, corner].min_by.with_index { |value, i| [(left + up - corner - value).abs, i] }
    end
  end

  test "expands palettes with transparency" do
    extra = Png.chunk("PLTE", [255, 0, 0, 0, 255, 0].pack("C*")) + Png.chunk("tRNS", [128].pack("C"))
    image = Png.decode(encode(3, 1, [0, 0b01000000].pack("C*"), depth: 1, color: 3, extra:))
    assert_equal [255, 0, 0, 128, 0, 255, 0, 255, 255, 0, 0, 128], image.pixels.bytes
  end

  test "expands gray levels of any depth" do
    assert_equal [0, 0, 0, 85, 85, 85, 170, 170, 170, 255, 255, 255],
                 Png.decode(encode(4, 1, [0, 0b00011011].pack("C*"), depth: 2, color: 0)).pixels.bytes
    assert_equal [0xAB] * 3, Png.decode(encode(1, 1, "\x00\xAB\xCD".b, depth: 16, color: 0)).pixels.bytes
    assert_equal [7, 7, 7, 9], Png.decode(encode(1, 1, "\x00\x07\x09".b, color: 4)).pixels.bytes
  end

  test "decodes interlaced images" do
    # A 2x2 image has pixels in passes 1, 6 and 7 only.
    data = [0, 1, 1, 1, 0, 2, 2, 2, 0, 3, 3, 3, 4, 4, 4].pack("C*")
    image = Png.decode(encode(2, 2, data, color: 2, interlace: 1))
    assert_equal [1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4], image.pixels.bytes
  end

  DEPTHS = { 0 => [1, 2, 4, 8, 16], 2 => [8, 16], 3 => [1, 2, 4, 8], 4 => [8, 16], 6 => [8, 16] }.freeze
  SAMPLES = { 0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4 }.freeze

  def blank(color, depth, palette: "\1\2\3", extra: "")
    row = "\0".b * (1 + (((64 * SAMPLES[color] * depth) + 7) / 8))
    encode(64, 64, row * 64, depth:, color:, extra: color == 3 ? Png.chunk("PLTE", palette) : extra)
  end

  test "decodes every depth of every color type to whole pixels" do
    DEPTHS.each do |color, depths|
      depths.each do |depth|
        image = Png.decode(blank(color, depth))
        assert_equal 64 * 64 * image.channels, image.pixels.bytesize, "color type #{color}, depth #{depth}"
      end
    end
  end

  # The pixels go to OpenGL, which reads past the end of a short buffer.
  test "rejects depths that the color type does not have" do
    DEPTHS.each do |color, depths|
      ([1, 2, 4, 8, 16] - depths).each do |depth|
        assert_raise(Obentou::Graphics::DecodeError, "color type #{color}, depth #{depth}") do
          Png.decode(blank(color, depth))
        end
      end
    end
  end

  test "rejects a palette with an incomplete color" do
    %w[a abcd abcde].each do |palette|
      assert_raise(Obentou::Graphics::DecodeError, palette) { Png.decode(blank(3, 8, palette:)) }
    end
  end

  data("gray" => [0, 8, "\0"], "deep gray" => [0, 16, ""], "RGB" => [2, 8, "\0" * 5], "deep RGB" => [2, 16, "\0" * 4])
  test "rejects an incomplete transparent color" do |(color, depth, transparency)|
    file = blank(color, depth, extra: Png.chunk("tRNS", transparency))
    assert_raise(Obentou::Graphics::DecodeError) { Png.decode(file) }
  end

  test "compares whole 16 bit samples with the transparent color" do
    extra = Png.chunk("tRNS", [0x0100].pack("n"))
    gray = encode(2, 1, [0, 0x0100, 0x0110].pack("Cn2"), depth: 16, color: 0, extra:)
    assert_equal [1, 1, 1, 0, 1, 1, 1, 255], Png.decode(gray).pixels.bytes

    samples = [0x0100, 0x0200, 0x0300, 0x0100, 0x0200, 0x0301]
    extra = Png.chunk("tRNS", samples.first(3).pack("n3"))
    rgb = encode(2, 1, [0, *samples].pack("Cn6"), depth: 16, color: 2, extra:)
    assert_equal [1, 2, 3, 0, 1, 2, 3, 255], Png.decode(rgb).pixels.bytes
  end

  # The specification asks for this.
  test "shows colors that the palette does not have as opaque black" do
    extra = Png.chunk("PLTE", [9, 9, 9, 8, 8, 8].pack("C*")) + Png.chunk("tRNS", [128].pack("C"))
    image = Png.decode(encode(4, 1, [0, 0b00011011].pack("C*"), depth: 2, color: 3, extra:))
    assert_equal [[9, 9, 9, 128], [8, 8, 8, 255], [0, 0, 0, 255], [0, 0, 0, 255]], image.pixels.bytes.each_slice(4).to_a
    image = Png.decode(encode(1, 1, "\0\2", color: 3, extra: Png.chunk("PLTE", "abcdef")))
    assert_equal [0, 0, 0], image.pixels.bytes
  end

  data("compression" => [1, 0, 0], "filter" => [0, 1, 0], "interlacing" => [0, 0, 2])
  test "rejects methods that no PNG has" do |methods|
    header = [1, 1, 8, 6, *methods].pack("NNC5")
    file = Png::SIGNATURE + Png.chunk("IHDR", header) + Png.chunk("IDAT", Zlib.deflate("\0abcd"))
    assert_raise(Obentou::Graphics::DecodeError) { Png.decode(file) }
  end

  # Ruby needs minutes to undo the filters of the largest pictures.
  test "rejects a picture that takes too much time" do
    file = encode(8192, 4096, "\0", depth: 16)
    error = assert_raise(Obentou::Graphics::DecodeError) { Png.decode(file) }
    assert_match(/too large/, error.message)
  end

  # The first one is an ordinary screenshot.
  data("allowed" => [3840, 2160, /incomplete/], "too large" => [4096, 2160, /too large/])
  test "limits the work to pictures of 3840x2160 pixels" do |(width, height, message)|
    error = assert_raise(Obentou::Graphics::DecodeError) { Png.decode(encode(width, height, "\0")) }
    assert_match(message, error.message)
  end

  test "ignores compressed data after the last row" do
    [1, 1000, 60_000].each do |extra|
      image = Png.decode(encode(1, 2, "\0abcd\0efgh#{"x" * extra}"))
      assert_equal "abcdefgh", image.pixels, "#{extra} more bytes"
    end
    data = [0, 1, 1, 1, 0, 2, 2, 2, 0, 3, 3, 3, 4, 4, 4, 9, 9].pack("C*")
    image = Png.decode(encode(2, 2, data, color: 2, interlace: 1))
    assert_equal [1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4], image.pixels.bytes
  end

  # The checksum comes after all pixels, and other programs only warn.
  data("missing" => "", "wrong" => "abcd")
  test "shows a picture whose checksum is damaged" do |checksum|
    header = [1, 2, 8, 6, 0, 0, 0].pack("NNC5")
    data = Zlib.deflate("\0abcd\0efgh").byteslice(0...-4) + checksum
    image = Png.decode(Png::SIGNATURE + Png.chunk("IHDR", header) + Png.chunk("IDAT", data) + Png.chunk("IEND", ""))
    assert_equal "abcdefgh", image.pixels
  end

  test "rejects damaged and oversized files" do
    assert_raise(Obentou::Graphics::DecodeError) { Png.decode("not a png") }
    assert_raise(Obentou::Graphics::DecodeError) { Png.decode(encode(2, 2, "\0")) }
    assert_raise(Obentou::Graphics::DecodeError) { Png.decode(encode(1_000_000, 1_000_000, "\0")) }
    assert_raise(Obentou::Graphics::DecodeError) { Png.decode(encode(1, 1, "\0" * 1_000_000)) }
    valid = Png.encode(4, 4, "\0" * 64)
    assert_raise(Obentou::Graphics::DecodeError) { Png.decode(valid.byteslice(0, 45)) }
  end

  # Damages the results of Zlib.deflate so many times before it works: the block
  # gets the right one. Yields a list with an entry for every call.
  def with_failing_deflate(failures, damage)
    calls = []
    original = Zlib.method(:deflate)
    replace_deflate do |data|
      calls << data.bytesize
      packed = original.call(data)
      calls.size <= failures ? damage.call(packed) : packed
    end
    yield calls
  ensure
    replace_deflate(&original)
  end

  # Ruby would warn about a method that is defined twice.
  def replace_deflate(&)
    Zlib.singleton_class.remove_method(:deflate)
    Zlib.define_singleton_method(:deflate, &)
  end

  test "encodes pixels in any encoding" do
    pixels = "\xFF\x00\u00E9"
    assert_equal Encoding::UTF_8, pixels.encoding
    assert_equal pixels.b, Png.decode(Png.encode(1, 1, pixels)).pixels
  end

  DAMAGES = {
    "an error" => ->(_) { raise Zlib::DataError, "data error" },
    "a part of the data" => ->(packed) { packed.byteslice(0...-10) },
    "other data" => ->(_) { "x\x9C\x03\x00\x00\x00\x00\x01".b }
  }.freeze

  data(DAMAGES)
  test "compresses again when a signal has led to" do |damage|
    pixels = Random.new(1).bytes(64)
    with_failing_deflate(2, damage) do |calls|
      assert_equal pixels, Png.decode(Png.encode(4, 4, pixels)).pixels
      assert_equal 3, calls.size
    end
  end

  data(DAMAGES)
  test "gives up when compressing always leads to" do |damage|
    with_failing_deflate(Float::INFINITY, damage) do |calls|
      assert_raise_kind_of(Zlib::Error) { Png.encode(1, 1, "abcd") }
      assert_equal 20, calls.size
    end
  end
end
