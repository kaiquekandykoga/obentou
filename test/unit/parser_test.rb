# frozen_string_literal: true

require "test_helper"

class ParserTest < Test::Unit::TestCase
  class Recorder
    attr_reader :calls

    def initialize = @calls = []

    %i[print execute csi esc osc dcs apc].each do |name|
      define_method(name) { |*args| @calls << [name, *args] }
    end
  end

  setup do
    @recorder = Recorder.new
    @parser = Obentou::Parser.new(@recorder)
  end

  def parse(*chunks)
    chunks.each { |chunk| @parser.feed(chunk.b) }
    @recorder.calls
  end

  test "groups printable text and separates controls" do
    assert_equal [[:print, "ab"], [:execute, 13], [:execute, 10], [:print, "c"]], parse("ab\r\nc")
  end

  data(
    "plain" => ["\e[1;31m", ["", "1;31", "", "m"]],
    "private" => ["\e[?25h", ["?", "25", "", "h"]],
    "intermediate" => ["\e[2 q", ["", "2", " ", "q"]]
  )
  test "parses control sequences" do |(input, expected)|
    assert_equal [[:csi, *expected]], parse(input)
  end

  test "gives the same result for any split of the input" do
    input = "a\e[1;31mé弁🍱\e]0;title\a\ePq#0~\e\\\e_Gi=1;AAAA\e\\\e(0z".b
    whole = parse(input)
    @recorder = Recorder.new
    @parser = Obentou::Parser.new(@recorder)
    split = parse(*input.each_char)
    merge = lambda do |calls|
      calls.chunk_while { |a, b| a[0] == :print && b[0] == :print }
           .map { |group| group[0][0] == :print ? [:print, group.map(&:last).join] : group[0] }
    end
    assert_equal merge.call(whole), merge.call(split)
  end

  test "parses escape sequences" do
    assert_equal [[:esc, "", "7"], [:esc, "(", "0"]], parse("\e7\e(0")
  end

  test "parses string sequences with either terminator" do
    assert_equal [[:osc, "0;hi"], [:osc, "2;yo"]], parse("\e]0;hi\a\e]2;yo\e\\")
    assert_equal [[:dcs, "", "0;1", "", "q", "#0~"]], parse("\eP0;1q#0~\e\\").last(1)
    assert_equal [[:apc, "Ga=T;AAAA"]], parse("\e_Ga=T;AAAA\e\\").last(1)
  end

  test "replaces invalid UTF-8" do
    assert_equal [[:print, "a\uFFFDb"]], parse("a\xFFb")
  end

  test "executes controls inside a control sequence" do
    assert_equal [[:execute, 8], [:csi, "", "2", "", "C"]], parse("\e[2\bC")
  end

  test "cancels a sequence" do
    assert_equal [[:print, "x"]], parse("\e[12\x18x")
    assert_equal [[:print, "x"]], parse("\e]0;abc\x18x").last(1)
  end

  test "an escape restarts an unfinished sequence" do
    assert_equal [[:csi, "", "1", "", "m"]], parse("\e[3\e[1m")
  end

  test "drops a string that is too long instead of buffering it forever" do
    parser = Obentou::Parser.new(@recorder, string_limit: 4)
    parser.feed("\e]0;too long\aok")
    assert_equal [[:print, "ok"]], @recorder.calls
  end

  LIMIT = Obentou::Parser::SEQUENCE_LIMIT

  # Cut anywhere, and also whole, since a complete sequence takes a shortcut.
  def each_split(input)
    [[input], [input[0, 1], input[1..]], [input[0, 5], input[5..]], input.scan(/.{1,1000}/m)].each do |chunks|
      @recorder = Recorder.new
      @parser = Obentou::Parser.new(@recorder)
      yield parse(*chunks)
    end
  end

  test "ignores a control sequence with too many parameters" do
    each_split("\e[#{"1" * (LIMIT + 1)}mok") { |calls| assert_equal "ok", calls.map(&:last).join }
    each_split("\e[1#{" " * LIMIT}qok") { |calls| assert_equal "ok", calls.map(&:last).join }
  end

  test "accepts a control sequence as long as the limit" do
    each_split("\e[#{"1" * LIMIT}m") { |calls| assert_equal [[:csi, "", "1" * LIMIT, "", "m"]], calls }
  end

  test "a sequence works after one that was too long" do
    each_split("\e[#{"1;" * LIMIT}m\e[1m") { |calls| assert_equal [[:csi, "", "1", "", "m"]], calls }
  end

  test "ignores an escape sequence with too many intermediates" do
    each_split("\e#{" " * (LIMIT + 1)}0ok") { |calls| assert_equal "ok", calls.map(&:last).join }
    each_split("\e#{" " * LIMIT}0") { |calls| assert_equal [[:esc, " " * LIMIT, "0"]], calls }
  end

  # Cuts the input after every byte, and also not at all.
  def assert_calls(expected, input)
    [[input], input.b.chars].each do |chunks|
      @recorder = Recorder.new
      @parser = Obentou::Parser.new(@recorder)
      calls = parse(*chunks).chunk_while { |a, b| a[0] == :print && b[0] == :print }
      assert_equal(expected, calls.map { |group| [*group[0][0...-1], group.map(&:last).join] })
    end
  end

  data("control sequence" => "\e[3é", "wide character" => "\e[3弁", "escape sequence" => "\eé",
       "intermediates" => "\e(é", "invalid byte" => "\e[3\xFF", "no-break space" => "\e[\u00A0")
  test "a character above ASCII abandons a sequence" do |input|
    assert_calls([[:print, "Hello"]], "#{input}Hello")
  end

  data(
    "IND" => ["\u0084", [:esc, "", "D"]],
    "NEL" => ["\u0085", [:esc, "", "E"]],
    "HTS" => ["\u0088", [:esc, "", "H"]],
    "RI" => ["\u008D", [:esc, "", "M"]],
    "CSI" => ["\u009B1;2m", [:csi, "", "1;2", "", "m"]],
    "OSC" => ["\u009D0;é\u009C", [:osc, "0;é"]],
    "DCS" => ["\u0090q#0\e\\", [:dcs, "", "", "", "q", "#0"]],
    "APC" => ["\u009FGa=t\u009C", [:apc, "Ga=t"]],
    "SOS" => ["\u0098text\u009C", nil],
    "PM" => ["\u009Etext\u009C", nil]
  )
  test "a C1 control is an escape sequence" do |(input, call)|
    after = [call, [:print, "x"]].compact
    assert_calls(call ? [[:print, "a"], *after] : [[:print, "ax"]], "a#{input}x")
    ["\e", "\e(", "\e[1", "\u009B1"].each { |unfinished| assert_calls(after, "#{unfinished}#{input}x") }
  end

  test "a string contains C1 controls other than its end" do
    assert_calls([[:osc, "0;a\u0085\u009Bb"], [:print, "x"]], "\e]0;a\u0085\u009Bb\u009Cx")
  end

  test "remembers how the last string ended" do
    endings = { "\a" => "\a", "\e\\" => "\e\\", "\u009C" => "\e\\" }
    endings.each do |ending, expected|
      parse("\e]0;x#{ending}")
      assert_equal expected, @parser.terminator
    end
  end

  data("FF" => ["\xFF", 1], "C0" => ["\xC0", 1], "F8" => ["\xF8", 1], "F5" => ["\xF5", 1],
       "E0 80" => ["\xE0\x80", 2], "ED A0" => ["\xED\xA0", 2], "F0 80" => ["\xF0\x80", 2],
       "F4 90" => ["\xF4\x90", 2], "continuation" => ["\x80", 1])
  test "shows at once bytes that cannot become a character" do |(bytes, count)|
    assert_equal [[:print, "a#{"\uFFFD" * count}"]], parse("a#{bytes}")
    assert_calls([[:print, "a#{"\uFFFD" * count}b"]], "a#{bytes}b")
  end

  data("2 bytes" => "é\u07FF", "3 bytes" => "\u0800\u1000\uD7FF\uE000\uFFFD",
       "4 bytes" => "\u{10000}\u{40000}\u{10FFFF}")
  test "waits for the rest of a character of" do |text|
    text.each_char do |char|
      (1...char.bytesize).each do |size|
        @recorder.calls.clear
        assert_empty parse(char.byteslice(0, size))
        assert_equal [[:print, char]], parse(char.byteslice(size..))
      end
    end
  end
end
