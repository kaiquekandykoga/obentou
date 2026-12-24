# frozen_string_literal: true

require "test_helper"

class OrientationTest < Test::Unit::TestCase
  Graphics = Obentou::Graphics

  START = "\xFF\xD8".b
  # The start of the picture data, and the end of the file.
  PICTURE = "\xFF\xDA\0\2pixels\xFF\xD9".b
  XMP = "http://ns.adobe.com/xap/1.0/\0<x:xmpmeta/>"
  SHORT = 3
  TURNED = {
    1 => %w[ABC DEF], 2 => %w[CBA FED], 3 => %w[FED CBA], 4 => %w[DEF ABC],
    5 => %w[AD BE CF], 6 => %w[DA EB FC], 7 => %w[FC EB DA], 8 => %w[CF BE AD]
  }.freeze

  setup do
    @before = Graphics::Decoder.fallback
    @picture = picture(%w[ABC DEF], 4)
    Graphics::Decoder.fallback = ->(_) { @picture }
  end

  teardown { Graphics::Decoder.fallback = @before }

  # Each letter is a pixel: "A" becomes the bytes "Aa01", or "Aa0" without alpha.
  def picture(rows, channels)
    pixels = rows.join.each_char.map { |letter| "#{letter}#{letter.downcase}01"[0, channels] }.join
    Graphics::Image.new(width: rows.first.size, height: rows.size, channels:, pixels:)
  end

  def segment(marker, data, length: data.bytesize + 2) = [0xFF, marker, length].pack("CCn") + data.b

  # A TIFF header and a directory with a width and the orientation.
  def tiff(value, short: "n", long: "N", order: short == "n" ? "MM" : "II", magic: 42, at: 8, entries: 2,
           type: SHORT, count: 1)
    order.b + [magic, at].pack(short + long) + ("\0" * (at.clamp(8, 100) - 8)) +
      [entries, 0x0100, SHORT, 1, 640, 0].pack("#{short}3#{long}#{short}2") +
      [0x0112, type, count, value, 0].pack("#{short}2#{long}#{short}2") + [0].pack(long)
  end

  def exif(...) = segment(0xE1, "Exif\0\0".b + tiff(...))
  def jpeg(*segments) = START + segments.join + PICTURE

  def shown(data)
    image = Graphics::Decoder.decode(data)
    [image.width, image.height, image.channels, image.pixels]
  end

  def assert_shown(rows, data, channels: 4)
    expected = picture(rows, channels)
    assert_equal [expected.width, expected.height, channels, expected.pixels], shown(data)
  end

  def assert_untouched(data) = assert_same(@picture, Graphics::Decoder.decode(data))

  data(TURNED.to_h { |value, rows| ["value #{value}", [value, rows]] })
  test "shows a photo as the camera was held" do |(value, rows)|
    [3, 4].each do |channels|
      @picture = picture(%w[ABC DEF], channels)
      assert_shown rows, jpeg(exif(value)), channels: channels
      assert_shown rows, jpeg(exif(value, short: "v", long: "V")), channels: channels
    end
  end

  # More columns than are turned at once.
  data(TURNED.keys.product([3, 4]).to_h { |value, channels| ["value #{value}, #{channels} bytes", [value, channels]] })
  test "turns every pixel of a wide photo" do |(value, channels)|
    width = 301
    pixels = Random.new(1).bytes(width * 3 * channels)
    @picture = Graphics::Image.new(width:, height: 3, channels:, pixels:)
    rows = pixels.scan(/.{#{channels}}/mn).each_slice(width).to_a
    rows = rows.transpose if value > 4
    rows = rows.reverse if [3, 4, 7, 8].include?(value)
    rows = rows.map(&:reverse) if [2, 3, 6, 7].include?(value)
    *size, turned = shown(jpeg(exif(value)))
    assert_equal [rows.first.size, rows.size, channels], size
    assert turned == rows.join, "the pixels are in other places" # A difference would fill the screen.
  end

  test "finds the orientation behind other segments" do
    others = [segment(0xE0, "JFIF\0"), segment(0xE1, XMP), segment(0xE1, "")]
    assert_shown TURNED[6], jpeg(*others, exif(6))
    assert_shown TURNED[6], jpeg(segment(0xE0, "JFIF\0"), "\xFF\xFF\xFF".b, exif(6))
    assert_shown TURNED[6], jpeg(exif(6, at: 20))
  end

  test "reads the entries that are there when their number is wrong" do
    assert_shown TURNED[6], jpeg(exif(6, entries: 0xFFFF))
  end

  test "leaves a photo without an orientation alone" do
    assert_untouched jpeg
    assert_untouched jpeg(segment(0xE1, XMP))
    assert_untouched jpeg(exif(6, entries: 1))
    assert_untouched START + PICTURE + exif(6)
    assert_untouched START + "\xFF\xD9".b + exif(6)
  end

  data(
    "value 0" => [0], "value 9" => [9], "large value" => [0xFFFF],
    "other type" => [6, { type: 4 }], "no values" => [6, { count: 0 }], "many values" => [6, { count: 0xFFFFFFFF }],
    "unknown byte order" => [6, { order: "XX" }], "wrong byte order" => [6, { order: "II" }],
    "wrong magic number" => [6, { magic: 43 }], "no entries" => [6, { entries: 0 }],
    "directory in the header" => [6, { at: 0 }], "directory after the end" => [6, { at: 0xFFFFFFFF }]
  )
  test "ignores a damaged orientation" do |(value, options)|
    assert_untouched jpeg(exif(value, **options.to_h))
  end

  test "ignores segments with a wrong length" do
    body = "Exif\0\0".b + tiff(6)
    [0, 1, 2, 20, 0xFFFF].each { |length| assert_untouched jpeg(segment(0xE1, body, length:)) }
    [0, 1, 0xFFFF].each { |length| assert_untouched jpeg(segment(0xE0, "JFIF\0", length:), exif(6)) }
  end

  # Millions of small segments would stop the terminal for many seconds.
  test "searches only the first megabyte" do
    segments = segment(0xE0, "") * ((1024 * 1024 / 4) - 100)
    assert_shown TURNED[6], jpeg(segments, exif(6))
    assert_untouched jpeg(segments, segment(0xE0, "") * 100, exif(6))
  end

  test "survives a photo that is cut anywhere" do
    file = START + segment(0xE1, XMP) + exif(6)
    (3...file.bytesize).each { |size| assert_untouched file.byteslice(0, size) }
    assert_shown TURNED[6], file
  end

  test "survives any damaged byte" do
    file = START + exif(6)
    (3...file.bytesize).each do |index|
      [0x00, 0x7F, 0xFF].each do |byte|
        damaged = file.dup.tap { |copy| copy.setbyte(index, byte) }
        assert_nothing_raised { Graphics::Decoder.decode(damaged) }
      end
    end
  end

  test "turns only JPEG files" do
    assert_untouched "RIFF".b + jpeg(exif(6))
    assert_untouched "\xFF\xD8".b + exif(6).byteslice(1..)
  end

  test "reports a photo that the fallback cannot read" do
    @picture = nil
    assert_raise_message("unsupported image format") { Graphics::Decoder.decode(jpeg(exif(6))) }
    Graphics::Decoder.fallback = nil
    assert_raise_message("unsupported image format") { Graphics::Decoder.decode(jpeg(exif(6))) }
  end
end
