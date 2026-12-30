# frozen_string_literal: true

require "test_helper"

class PlaceholderTest < Test::Unit::TestCase
  include TerminalHelpers

  Placeholder = Obentou::Graphics::Placeholder

  test "knows the diacritics of kitty for the numbers from 0 to 296" do
    diacritics = Placeholder::DIACRITICS
    assert_equal 297, diacritics.uniq.size
    assert_equal [0x305, 0x30D, 0x30E, 0x310, 0x312], diacritics.first(5)
    assert_equal [0xFE26, 0x10A0F, 0x10A38, 0x1D185, 0x1D244], diacritics.values_at(282, 283, 284, 285, 296)
    assert_equal diacritics.sort, diacritics
  end

  test "writes a row and a column in every cell" do
    assert_equal ["\e[38;5;42m\u{10EEEE}\u0305\u0305\u{10EEEE}\u0305\u030D\e[39m",
                  "\e[38;5;42m\u{10EEEE}\u030D\u0305\u{10EEEE}\u030D\u030D\e[39m"],
                 Placeholder.rows(id: 42, cols: 2, rows: 2)
  end

  data("one that a palette has" => [255, "38;5;255"], "a larger one" => [256, "38;2;0;1;0"],
       "the largest one" => [0xFFFFFE, "38;2;255;255;254"])
  test "writes the id as a color" do |(id, color)|
    assert_equal ["\e[#{color}m\u{10EEEE}\u0305\u0305\e[39m"], Placeholder.rows(id:, cols: 1, rows: 1)
  end

  data("none" => 0, "negative" => -1, "too large" => 1 << 24)
  test "refuses an id that is no color" do |id|
    assert_raise(ArgumentError) { Placeholder.rows(id:, cols: 1, rows: 1) }
  end

  test "leaves out the columns that have no diacritic, and the rows" do
    rows = Placeholder.rows(id: 1, cols: 299, rows: 298)
    assert_equal 297, rows.size
    assert_equal 299, rows.first.count("\u{10EEEE}")
    assert_true rows.first.end_with?("\u0305\u{1D244}\u{10EEEE}\u0305\u{10EEEE}\u0305\e[39m")
  end

  test "reads the numbers of a cell" do
    assert_equal [], Placeholder.numbers(0x10EEEE)
    assert_equal [1, 0, 2], Placeholder.numbers("\u{10EEEE}\u030D\u0305\u030E")
    assert_equal [1, 0, 2], Placeholder.numbers("\u{10EEEE}\u030D\u0305\u030E\u0305")
    assert_equal [1, nil], Placeholder.numbers("\u{10EEEE}\u030D\u0301")
    assert_nil Placeholder.numbers(65)
    assert_nil Placeholder.numbers("e\u0305")
  end

  test "every diacritic joins the cell, also when the input is cut at every byte" do
    terminal = build_terminal(cols: 297, rows: 1)
    terminal.feed("\e[?7l")
    text = Placeholder::DIACRITICS.map { |code| [0x10EEEE, code, code, code].pack("U*") }
    text.join.each_byte { |byte| terminal.feed(byte.chr) }
    assert_equal text, terminal.screen.lines.first.chars
  end
end
