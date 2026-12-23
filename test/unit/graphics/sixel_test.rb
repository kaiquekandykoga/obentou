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

  data("select 0" => "0;0", "select 2" => "0;2", "not given" => "")
  test "fills the background with color register 0" do |params|
    image = decode("\"1;1;2;6#0;2;100;100;100#1;2;100;0;0#1~", params)
    assert_equal [RED, [255, 255, 255, 255]], [pixel(image, 0, 0), pixel(image, 1, 0)]
  end

  test "a transparent background does not use color register 0" do
    image = decode("\"1;1;2;6#0;2;100;100;100#1;2;100;0;0#1~", "0;1")
    assert_equal CLEAR, pixel(image, 1, 0)
  end

  # DEC: the raster attributes do not limit the size of the image.
  test "draws bands below the raster attributes" do
    image = decode("\"1;1;3;4#1;2;100;0;0#1~~~-~~~-@")
    assert_equal [3, 13], [image.width, image.height]
    assert_equal RED, pixel(image, 0, 12)
    assert_equal 10, decode("\"1;1;3;10~~~-~~~").height
  end

  test "draws with color register 3 until a color is selected" do
    assert_equal [51, 204, 51, 255], pixel(decode("~"), 0, 0)
  end

  test "repeating zero times draws once" do
    assert_equal 2, decode("!0~!0~").width
  end

  test "ignores line breaks and spaces inside commands" do
    image = decode("#1;2;\r\n100;0;0#1!\n1 2~\n-~")
    assert_equal [12, 12], [image.width, image.height]
    assert_equal RED, pixel(image, 11, 0)
  end

  data("nothing" => 0, "more" => 3)
  test "only selects a register when the color system is unknown" do |system|
    assert_equal pixel(decode("#1~"), 0, 0), pixel(decode("#1;#{system};100;0;0~"), 0, 0)
  end

  data("green" => ["#1;2;;100;", [0, 255, 0, 255]], "blue" => ["#1;2;;;100", [0, 0, 255, 255]],
       "red" => ["#1;2;100", [255, 0, 0, 255]], "HLS" => ["#1;1;;50;100", [0, 0, 255, 255]])
  test "missing parts of a color are zero" do |(command, expected)|
    assert_equal expected, pixel(decode("#{command}#1~"), 0, 0)
  end

  test "a missing register is the first one" do
    assert_equal pixel(decode("#0~"), 0, 0), pixel(decode("#~"), 0, 0)
  end

  # The first two raster attributes are the height and the width of a pixel.
  data("high" => ["2;1", [2, 12]], "wide" => ["1;3", [6, 6]], "square" => ["5;5", [2, 6]], "zero" => ["0;0", [2, 6]],
       "missing" => [";", [2, 6]], "both" => ["4;6", [6, 12]], "too much" => ["999;1", [2, 60]])
  test "draws pixels in the shape of the raster attributes" do |(shape, size)|
    image = decode("\"#{shape};2;6#1;2;100;0;0#1@~")
    assert_equal size, [image.width, image.height]
    assert_equal RED, pixel(image, 0, 0)
    assert_equal CLEAR, pixel(image, 0, image.height - 1)
    assert_equal RED, pixel(image, image.width - 1, image.height - 1)
    assert_equal image.width * image.height * 4, image.pixels.bytesize
  end

  test "counts all pixels of large ones" do
    assert_raise(Obentou::Graphics::DecodeError) { decode("\"10;1;1000;2000@") }
  end

  # Blank columns make the image wide without the cost of drawing it.
  test "stops drawing as soon as there are too many pixels" do
    decoder = Obentou::Graphics::Sixel.new("0;1", "!16384?#{"-@" * 2000}")
    assert_raise(Obentou::Graphics::DecodeError) { decoder.decode }
    assert_operator decoder.instance_variable_get(:@scanner).pos, :<, 400
  end

  test "counts rows that become wide after they were drawn" do
    assert_raise(Obentou::Graphics::DecodeError) { decode("#{"-@" * 171}!16384?") }
  end

  test "counts the pixels of the raster attributes" do
    assert_raise(Obentou::Graphics::DecodeError) { decode("\"1;1;16384;1025@") }
  end

  test "reads numbers with many digits quickly" do
    digits = "9" * 1_000_000
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    image = decode("\"1;1;#{digits};1##{digits};2;#{digits};#{digits};#{digits}!#{digits}~", "0;#{digits}")
    assert_equal Obentou::Graphics::MAX_SIDE, image.width
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1
  end

  test "limits its size" do
    assert_operator decode("!99999999~").width, :<=, Obentou::Graphics::MAX_SIDE
    assert_nil decode("")
  end
end
