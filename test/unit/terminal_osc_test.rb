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
end
