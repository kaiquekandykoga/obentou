# frozen_string_literal: true

require "test_helper"
require "objspace"

class SixelTest < Test::Unit::TestCase
  RED = [255, 0, 0, 255].freeze
  CLEAR = [0, 0, 0, 0].freeze

  def decode(data, params = "0;1")
    Obentou::Graphics::Sixel.decode(params, data)
  end

  def pixel(image, x, y) = image.pixels.byteslice(((y * image.width) + x) * 4, 4).bytes

  # The best of three: a virtual machine can make any of them slower, but none
  # faster, and slow code is slow in all of them.
  def processor_time
    Array.new(3) do
      GC.start
      started = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      yield
      Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - started
    end.min
  end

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
    data = "\"1;1;#{digits};1##{digits};2;#{digits};#{digits};#{digits}!#{digits}~"
    image = nil
    assert_operator processor_time { image = decode(data, "0;#{digits}") }, :<, 1
    assert_equal Obentou::Graphics::MAX_SIDE, image.width
  end

  test "limits its size" do
    assert_operator decode("!99999999~").width, :<=, Obentou::Graphics::MAX_SIDE
    assert_nil decode("")
  end

  PALETTE = { 0 => ".", 0xFF0000FF => "r", 0x0000FFFF => "b", 0xFFFFFFFF => "w", 0x000000FF => "k" }.freeze
  COLORS = "#0;2;100;100;100#1;2;100;0;0#2;2;0;0;100"

  # One letter for each pixel.
  def drawing(image)
    image.pixels.unpack("N*").map { |color| PALETTE.fetch(color) }.each_slice(image.width).map(&:join)
  end

  data("transparent" => ["0;1", "."], "opaque" => ["0;0", "w"])
  test "fills blank rows, short rows and gaps with the background" do |(params, blank)|
    image = decode("\"1;1;5;8#{COLORS}#1@?@$#2?A$#1!4C-?@", params)
    expected = %w[r.r.. .b... rrrr. ..... ..... ..... .r... .....]
    assert_equal expected.map { |row| row.tr(".", blank) }, drawing(image)
  end

  data("before drawing" => "#0;2;0;0;100#1@#0?@", "after drawing" => "#0;2;0;0;100#1@#0?@#0;2;100;100;100")
  test "the background is the last value of color register 0" do |data|
    blank = data.end_with?("#0?@") ? "b" : "w"
    image = decode("\"1;1;4;2#1;2;100;0;0#{data}", "0;0")
    assert_equal ["r#{blank}b#{blank}", blank * 4], drawing(image)
  end

  data("wide" => ["1;2", ["rr..bb..", "........", "..rr....", "........"]],
       "high" => ["2;1", ["r.b.", "r.b.", "....", "....", ".r..", ".r..", "....", "...."]],
       "both" => ["2;3", ["rrr...bbb...", "rrr...bbb...", "............", "............",
                          "...rrr......", "...rrr......", "............", "............"]])
  test "repeats drawn and blank pixels to get their shape" do |(shape, expected)|
    assert_equal expected, drawing(decode("\"#{shape};4;4#{COLORS}#1@C#2@"))
  end

  test "the raster attributes cut the last band and do not limit its width" do
    assert_equal %w[rrr rrr], drawing(decode("\"1;1;1;2#{COLORS}#1~~~"))
    assert_equal ["r."] + (["r."] * 5) + ["bb"], drawing(decode("\"1;1;1;7#{COLORS}#1~-#2~~"))
  end

  test "equal rows next to each other can have other neighbors" do
    assert_equal %w[rr rr bb rr .. rr], drawing(decode("#{COLORS}#1!2B$!2G$!2_$#2!2C"))
  end

  # Twenty bytes can declare millions of pixels, and a file can have many of them.
  data("blank rows" => "\"1;1;4000;4000?", "rows that end early" => "\"1;1;16384;1000~",
       "wide pixels" => "\"1;10;1600;1000@", "high pixels" => "\"10;1;16000;100@")
  test "declared pixels that are not drawn cost nothing" do |data|
    decode("~") # Loads what is only allocated once.
    before = GC.stat(:total_allocated_objects)
    decode(data)
    assert_operator GC.stat(:total_allocated_objects) - before, :<, 300
  end

  # The memory of an object and of everything that it refers to, without classes.
  def memory(object)
    seen = Set.new.compare_by_identity
    waiting = [object]
    while (one = waiting.pop)
      next if one.is_a?(Module) || one.is_a?(ObjectSpace::InternalObjectWrapper) || !seen.add?(one)

      waiting.concat(ObjectSpace.reachable_objects_from(one) || [])
    end
    seen.sum { |one| ObjectSpace.memsize_of(one) }
  end

  RED_PIXEL = "#1;2;100;0;0#1@"

  # Many of them can be sent at once, and most are never on the screen.
  data("square" => ["\"1;1;4096;4096", 4096, 4096], "wide" => ["\"1;10;1600;1000", 16_000, 1000],
       "high" => ["\"10;1;1600;1000", 1600, 10_000])
  test "builds declared pixels only when they are asked for" do |(raster, width, height)|
    image = decode("#{raster}#{RED_PIXEL}")
    size = width * height * 4
    assert_equal [width, height, size], [image.width, image.height, image.bytesize]
    assert_operator memory(image), :<, 100_000
    assert_equal size, image.pixels.bytesize
    assert_equal [RED, CLEAR, CLEAR], [pixel(image, 0, 0), pixel(image, 100, 0), pixel(image, width - 1, height - 1)]
  end

  test "builds the pixels once" do
    image = decode("\"1;1;4096;4096#{RED_PIXEL}")
    assert_same image.pixels, image.pixels
    assert_same image.pixels, image.frames.first.pixels
    assert_equal image.pixels.bytesize, image.bytesize
  end

  # The limits count the bytes of the pixels, so more must not be kept.
  data("wide rows" => "#1!16384A$!8000@-" * 40, "narrow rows" => "#1@$#2A$#3C$#4G$#5O$#6_-" * 2000,
       "rows of a large picture" => "\"1;1;4096;4096#{"#1@$#2A$#3C$#4G$#5O$#6_-" * 600}")
  test "does not keep more than the pixels until then" do |data|
    image = decode(data)
    assert_operator memory(image), :<, (image.bytesize * 1.5) + 10_000
  end

  # A repeat of a few bytes paints thousands of pixels, and output can be full of such images.
  data("one" => "!9999~", "after a gap" => "?!9999~", "short ones around it" => "~!9999~~",
       "narrow and wide" => "@$!9999~", "over each other" => "!9999~$#1!9999N", "side by side" => "!5000~#1!5000N")
  test "the time for repeats follows the bytes and not the pixels" do |data|
    assert_operator processor_time { (65_536 / (data.bytesize + 5)).times { decode(data) } }, :<, 1
  end

  data("one" => "!40~", "over all of another one" => "!30~$#1!40N", "over a part" => "!40~$?#1!9N$!35?#2!9@",
       "after gaps" => "!5?!40~!5?#1!40N", "with wide pixels" => "\"1;3;40;6!9?!20~#1!20N$#2~@A",
       "many short ones" => "!90~$#{"#1~#2N?" * 30}", "one after many short ones" => "#{"#1~#2N?" * 30}$#1!50F")
  test "repeats draw the same as single sixels" do |data|
    data = "#{COLORS}#1#{data}"
    singles = data.gsub(/!(\d+)(.)/) { Regexp.last_match(2) * Regexp.last_match(1).to_i }
    ["0;1", "0;0"].each { |params| assert_equal decode(singles, params).pixels, decode(data, params).pixels }
  end
end
