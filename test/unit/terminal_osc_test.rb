# frozen_string_literal: true

require "test_helper"

class TerminalOscTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)

  test "ignores an address that is too long" do
    limit = Obentou::Terminal::Osc::LINK_LIMIT
    longest = "http://#{"a" * (limit - 7)}"
    feed("\e]8;;#{longest}\ax\e]8;;#{longest}a\ay")
    assert_equal longest, style_at(@terminal, 0, 0).link
    assert_nil style_at(@terminal, 1, 0).link
    assert_equal "xy", screen_text(@terminal)[0]
  end

  test "counts the bytes of an address" do
    feed("\e]8;;http://#{"é" * (Obentou::Terminal::Osc::LINK_LIMIT / 2)}\ax")
    assert_nil style_at(@terminal, 0, 0).link
  end

  data("title" => "2", "title and icon" => "0")
  test "cuts a long" do |code|
    limit = Obentou::Terminal::Osc::TITLE_LIMIT
    feed("\e]#{code};#{"弁" * (limit + 1)}\a")
    assert_equal "弁" * limit, @terminal.title
    assert_equal [[:title, "弁" * limit]], @events
  end

  QUERIES = { "10" => "10", "11" => "11", "12" => "12", "17" => "17", "4;1" => "4" }.freeze

  data(QUERIES.keys.to_h { |query| ["OSC #{query}", query] })
  test "answers with the terminator of the question" do |query|
    { "\a" => "\a", "\e\\" => "\e\\", "\u009C" => "\e\\" }.each do |ending, expected|
      @replies.clear
      feed("\e]#{query};?#{ending}")
      assert_match(%r{\A\e\]#{query};rgb:\h{4}/\h{4}/\h{4}#{Regexp.escape(expected)}\z}, @replies)
    end
  end

  test "accepts colors with long components" do
    feed("\e]11;#ffff00008080\a")
    assert_equal 0xFF0080, @terminal.palette.background
  end

  test "remembers a limited number of styles" do
    limit = Obentou::Terminal::STYLE_CACHE_LIMIT
    (limit + 10).times { |index| feed("\e]8;;http://a.b/#{index}\a\e[1mx\e[0m") }
    remembered = @terminal.instance_variable_get(:@style_cache).values.sum(&:size)
    assert_operator remembered, :<=, limit
  end

  data("missing" => %w[22 23 A], "zero" => %w[22;0 23;0 A], "window" => %w[22;2 23;2 A],
       "icon" => %w[22;1 23;1 B], "only the icon restored" => %w[22 23;1 B])
  test "the title stack is about the window with a parameter that is" do |(save, restore, expected)|
    feed("\e]2;A\a\e[#{save}t\e]2;B\a\e[#{restore}t")
    assert_equal expected, @terminal.title
  end

  data("a line break" => "a%0Ab", "a null" => "a%00", "a raw tab" => "a\tb", "a delete" => "a%7F",
       "a C1 control" => "a%C2%9B",
       "bytes that are not UTF-8" => "%FF")
  test "ignores a working directory with" do |path|
    feed("\e]7;file://h/tmp\a\e]7;file://h/#{path}\a")
    assert_equal "/tmp", @terminal.cwd
    assert_equal [[:cwd, "/tmp"]], @events
  end

  test "accepts a working directory with any other character" do
    feed("\e]7;file:///%E5%BC%81%25%20+;弁\a")
    assert_equal "/弁% +;弁", @terminal.cwd
  end

  data("a word" => "4;foo;#ffffff", "nothing" => "4;;#ffffff", "a number and more" => "4;0x;#ffffff",
       "too high" => "4;256;#ffffff", "a word to reset" => "104;foo", "nothing to reset" => "104;;")
  test "ignores a color index that is" do |command|
    @terminal.palette[0] = 0x123456
    feed("\e]#{command}\a")
    assert_equal 0x123456, @terminal.palette[0]
  end

  data("no index" => "104", "an empty index" => "104;", "its index" => "104;7;0")
  test "resets a color with" do |command|
    original = @terminal.palette[0]
    feed("\e]4;0;#123456\a")
    assert_equal 0x123456, @terminal.palette[0]
    feed("\e]#{command}\a")
    assert_equal original, @terminal.palette[0]
  end

  test "a title has no control characters" do
    feed("\e]2;a\nb\r\n\tc\u0085\u007Fd\a")
    assert_equal "a b c d", @terminal.title
    assert_equal [[:title, "a b c d"]], @events
  end

  test "accepts the names of colors" do
    feed("\e]12;red\a\e]11;Dark Green\a\e]4;1;GREY\a\e]10;blurple\a")
    palette = @terminal.palette
    assert_equal [0xFF0000, 0x006400, 0xBEBEBE], [palette.cursor, palette.background, palette[1]]
    assert_equal palette.theme.foreground, palette.foreground
  end

  test "the number of a command can start with zeros" do
    feed("\e]02;a\a\e]004;1;#123456\a")
    assert_equal ["a", 0x123456], [@terminal.title, @terminal.palette[1]]
  end

  data("letters" => "2x;a", "a space" => " 2;a", "nothing" => ";a", "a sign" => "+2;a")
  test "ignores a command whose number has" do |command|
    feed("\e]#{command}\a")
    assert_empty @events
  end

  test "ignores a working directory that is too long" do
    limit = Obentou::Terminal::Osc::PATH_LIMIT
    feed("\e]7;file://h/#{"a" * (limit - 1)}\a\e]7;file://h/#{"b" * limit}\a")
    assert_equal "/#{"a" * (limit - 1)}", @terminal.cwd
  end

  # -- Lists of colors -----------------------------------------------------

  test "sets all colors in one command" do
    feed("\e]4;#{(0..255).map { |index| "#{index};##{format("%06x", index)}" }.join(";")}\a")
    assert_equal (0..255).to_a, colors
  end

  test "answers for all colors in one command" do
    feed("\e]4;#{(0..255).map { |index| "#{index};?" }.join(";")}\a")
    assert_equal((0..255).map(&:to_s), @replies.scan(/\e\]4;(\d+);rgb:/).flatten)
  end

  test "resets all colors in one command" do
    original = colors
    256.times { |index| @terminal.palette[index] = 0x123456 }
    feed("\e]104;#{(0..255).to_a.join(";")}\a")
    assert_equal original, colors
  end

  test "ignores the colors to set after the first 256" do
    original = @terminal.palette[2]
    feed("\e]4;#{"1;#123456;" * 256}2;#123456\a")
    assert_equal [0x123456, original], [@terminal.palette[1], @terminal.palette[2]]
  end

  test "ignores the questions about colors after the first 256" do
    feed("\e]4;#{"1;?;" * 256}2;?\a")
    assert_equal ["1"] * 256, @replies.scan(/\e\]4;(\d+);rgb:/).flatten
  end

  test "ignores the colors to reset after the first 256" do
    original = @terminal.palette[1]
    feed("\e]4;1;#123456;2;#123456\a\e]104;#{"1;" * 256}2\a")
    assert_equal [original, 0x123456], [@terminal.palette[1], @terminal.palette[2]]
  end

  test "answers for consecutive codes up to the last known one" do
    feed("\e]10;#{(["?"] * 20).join(";")}\a")
    assert_equal %w[10 11 12 17], @replies.scan(/\e\](\d+);rgb:/).flatten
  end

  # A program could freeze the terminal with a list of millions of entries.
  data("colors to set" => "4;#{"x;y;" * 50_000}", "colors to reset" => "104;#{"x;" * 100_000}",
       "consecutive codes" => "10;#{"x;" * 100_000}")
  test "does not split an endless list of" do |command|
    before = GC.stat(:total_allocated_objects)
    feed("\e]#{command}\a")
    assert_operator GC.stat(:total_allocated_objects) - before, :<, 10_000
  end

  # -- Clipboard -----------------------------------------------------------

  data("no target" => "", "the clipboard" => "c", "the selection" => "s", "the primary selection too" => "pc",
       "the default of xterm" => "s0", "many targets" => "#{"p" * 100_000}c")
  test "writes the clipboard for" do |targets|
    feed("\e]52;#{targets};YmVudG8=\a")
    assert_equal [[:clipboard, "bento"]], @events
  end

  data("the primary selection" => "p", "the secondary selection" => "q", "a cut buffer" => "0",
       "several others" => "p0", "an unknown target" => "弁", "many others" => "p" * 100_000)
  test "leaves the clipboard alone for" do |targets|
    feed("\e]52;#{targets};YmVudG8=\a")
    assert_empty @events
  end

  # As in xterm, which waits for the second semicolon.
  data("nothing" => "", "a target" => ";c", "an empty target" => ";")
  test "leaves the clipboard alone without data after" do |text|
    feed("\e]52#{text}\a")
    assert_empty @events
  end

  data("a target" => "c", "no target" => "")
  test "empties the clipboard for empty data after" do |targets|
    feed("\e]52;#{targets};\a")
    assert_equal [[:clipboard, ""]], @events
  end

  private

  def colors = Array.new(256) { |index| @terminal.palette[index] }
end
