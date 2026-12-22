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
end
