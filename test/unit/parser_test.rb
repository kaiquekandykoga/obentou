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
end
