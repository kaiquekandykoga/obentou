# frozen_string_literal: true

require "test_helper"

# Sequences that change a rectangle of cells, wherever the cursor is.
class TerminalRectanglesTest < Test::Unit::TestCase
  include TerminalHelpers

  LETTERS = "\e[Habcdef\e[2;1Hghijkl\e[3;1Hmnopqr"

  setup do
    @terminal = build_terminal(cols: 6, rows: 3)
    feed("#{LETTERS}\e[1;2H")
  end

  def feed(text) = @terminal.feed(text)
  def screen = @terminal.screen
  def text = screen_text(@terminal)

  data("a rectangle" => ["88;2;2;3;4", %w[abcdef gXXXkl mXXXqr]],
       "the whole screen" => ["88", %w[XXXXXX XXXXXX XXXXXX]],
       "zeros" => ["88;0;0;0;0", %w[XXXXXX XXXXXX XXXXXX]],
       "a part that is outside" => ["88;3;5;99;99", %w[abcdef ghijkl mnopXX]],
       "the last row, when it is below the screen" => ["88;99;1;99;2", %w[abcdef ghijkl XXopqr]],
       "Latin characters" => ["233;1;1;1;1", %w[ébcdef ghijkl mnopqr]],
       "nothing upside down" => ["88;3;1;2;4", %w[abcdef ghijkl mnopqr]],
       "nothing from right to left" => ["88;1;4;3;2", %w[abcdef ghijkl mnopqr]],
       "no control" => ["10;1;1;2;2", %w[abcdef ghijkl mnopqr]],
       "no DEL" => ["127;1;1;2;2", %w[abcdef ghijkl mnopqr]],
       "no C1 control" => ["155;1;1;2;2", %w[abcdef ghijkl mnopqr]],
       "no other character" => ["256;1;1;2;2", %w[abcdef ghijkl mnopqr]],
       "nothing without a character" => ["", %w[abcdef ghijkl mnopqr]])
  test "DECFRA fills" do |(params, rows)|
    feed("\e[#{params}$x")
    assert_equal rows, text
    assert_equal [1, 0], cursor(@terminal)
    assert_empty screen.history
  end

  test "DECFRA uses the current style" do
    feed("\e[1;44m\e[88;1;1;1;2$x")
    assert_equal([[4, true], [4, true], [nil, false]], (0..2).map do |x|
      [style_at(@terminal, x, 0).bg, style_at(@terminal, x, 0).bold?]
    end)
  end

  test "DECERA erases, also protected cells" do
    feed("\e[1\"q\e[2;2HXYZ\e[0\"q\e[44m\e[2;2;3;3$z")
    assert_equal ["abcdef", "g  Zkl", "m  pqr"], text
    assert_equal [4, nil], [style_at(@terminal, 1, 1).bg, style_at(@terminal, 3, 1).bg]
    assert_equal [4, 1], cursor(@terminal)
  end

  test "DECSERA leaves protected cells" do
    feed("\e[1\"q\e[2;3HX\e[0\"q\e[1;2;3;4${")
    assert_equal ["a   ef", "g X kl", "m   qr"], text
  end

  data("a copy" => ["1;1;2;2;1;2;5;1", %w[abcdef ghijab mnopgh]],
       "a copy to the right that overlaps" => ["1;1;1;5;1;1;2;1", %w[aabcde ghijkl mnopqr]],
       "a copy to the left that overlaps" => ["1;2;1;6;1;1;1;1", %w[bcdeff ghijkl mnopqr]],
       "a copy down that overlaps" => ["1;1;2;6;1;2;1;1", %w[abcdef abcdef ghijkl]],
       "a copy up that overlaps" => ["2;1;3;6;1;1;1;1", %w[ghijkl mnopqr mnopqr]],
       "other pages" => ["1;1;1;1;7;3;6;9", %w[abcdef ghijkl mnopqa]],
       "nothing upside down" => ["2;1;1;6;1;1;1;1", %w[abcdef ghijkl mnopqr]],
       "defaults" => ["2", %w[ghijkl mnopqr mnopqr]],
       "a part that is outside" => ["1;1;3;6;1;3;5;1", %w[abcdef ghijkl mnopab]])
  test "DECCRA makes" do |(params, rows)|
    feed("\e[#{params}$v")
    assert_equal rows, text
    assert_equal [1, 0], cursor(@terminal)
  end

  test "DECCRA copies the styles" do
    feed("\e[41m\e[1;1HX\e[1;1;1;1;1;3;3;1$v")
    assert_equal 1, style_at(@terminal, 2, 2).bg
  end

  data("DECFRA" => ["\e[88;1;1;9;9$x", %w[abcdef gXXXkl mXXXqr]],
       "DECERA" => ["\e[2;2;2;2$z", ["abcdef", "ghijkl", "mn pqr"]],
       "DECCRA" => ["\e[1;1;1;3;1;2;2;1$v", %w[abcdef ghijkl mnhiqr]])
  test "origin mode counts from the margins:" do |(sequence, rows)|
    feed("\e[?69h\e[2;4s\e[2;3r\e[?6h#{sequence}")
    assert_equal rows, text
  end

  data("DECFRA" => ["\e[88;1;3;1;4$x", " XX "], "DECERA" => ["\e[1;3;1;4$z", ""], "DECSERA" => ["\e[1;3;1;4${", ""],
       "the target of DECCRA" => ["\e[2;1;2;2;1;1;3$v", " gh "], "the source of DECCRA" => ["\e[1;3;1;4;1;2;1$v", "一二"])
  test "wide characters that are cut become blanks:" do |(sequence, row)|
    feed("\e[2K\e[1;2H一二#{sequence}")
    assert_equal row.rstrip, text[0].sub(/\A /, "").rstrip
    assert_equal "  ijkl", text[1] if sequence.end_with?("1$v") && sequence.include?("1;2;1$v")
  end

  test "a row whose end is erased does not continue in the next one" do
    feed("\e[2J\e[Habcdefgh")
    assert_true screen.lines[0].wrapped
    feed("\e[1;2;1;3$z")
    assert_true screen.lines[0].wrapped
    feed("\e[1;5;1;6$z")
    assert_false screen.lines[0].wrapped
  end

  test "text replaces the parts of images, and kitty images stay" do
    [true, false].each { |erasable| screen.placements << placement(erasable) }
    feed("\e[88;1;1;2;3$x")
    assert_equal([[3, true], [3, true], [0, false]], screen.placements.map { |each| [each.col, each.erasable] })
  end

  def placement(erasable)
    image = Obentou::Graphics::Image.new(width: 4, height: 2, channels: 4, pixels: "\0" * 32)
    Obentou::Graphics::Placement.new(image:, row: 0, col: 0, cols: 4, rows: 2, width: 4, height: 2, erasable:)
  end

  test "a wrap that is pending stays so" do
    feed("\e[1;6HF\e[88;3;1;3;1$xG")
    assert_equal "Ghijkl", text[1]
  end

  test "changed rows are drawn again" do
    ["\e[88;2;1;2;1$x", "\e[2;1;2;1$z", "\e[2;1;2;2${", "\e[1;1;1;1;1;2;1$v"].each do |sequence|
      screen.lines.each { |line| line.cache = :old }
      feed(sequence)
      assert_equal [:old, nil, :old], screen.lines.map(&:cache), sequence.dump
    end
  end

  test "the sequences can arrive in pieces" do
    "\e[88;1;1;1;2$x\e[1;1;1;2;1;2;1;1$v\e[3;1;3;2$z".each_char { |char| feed(char) }
    assert_equal ["XXcdef", "XXijkl", "  opqr"], text
  end
end
