# frozen_string_literal: true

require "test_helper"

# What belongs to a row: the row it continues in, and the images on it.
class TerminalRowsTest < Test::Unit::TestCase
  include TerminalHelpers

  PIXEL = "\e_Ga=T,q=2,C=1,s=1,v=1;AAAAAA==\e\\"

  setup { @terminal = build_terminal(cols: 5) }

  def feed(text) = @terminal.feed(text)

  def rewrapped
    @terminal.resize(20, @terminal.rows)
    (@terminal.screen.history + @terminal.screen.lines).map { |line| line.text.rstrip }.reject(&:empty?)
  end

  data(
    "erased line" => ["aaaaabb\r\e[2Knew", %w[aaaaa new]],
    "line erased up to its end" => ["aaaaabbbbb\e[1K\rnew", %w[aaaaa new]],
    "display erased from the start of a row" => ["aaaaabb\r\e[Jnew", %w[aaaaa new]],
    "display erased up to the end of a row" => ["aaaaabbbbbcc\e[2;5H\e[1J\e[2;1Hnew", %w[new cc]],
    "erased display below the history" => ["1\r\n2\r\naaaaabbbbbcc\n\n\e[H\e[2Jnew", %w[1 2 aaaaa new]],
    "inserted line" => ["aaaaabb\e[Lnew", %w[aaaaa new bb]],
    "inserted line that pushes out the continuation" => ["\e[3;1Haaaaabb\e[H\e[L\e[4;1H\nnew", %w[aaaaa new]],
    "deleted line" => ["aaaaabb\r\nzz\e[2;1H\e[M", %w[aaaaa zz]],
    "deleted line below the history" => ["1\r\n2\r\naaaaabbbbbcc\n\n\e[H\e[M", %w[1 2 aaaaa cc]],
    "scrolled region" => ["aaaaabb\r\nzz\e[2;3r\e[S", %w[aaaaa zz]],
    "scrolled region that a row continues below" => ["\r\naaaaabb\e[1;2r\e[S\e[2;1Hnew", %w[aaaaa new bb]],
    "region scrolled down" => ["aaaaabb\e[2;3r\e[T\e[2;1Hnew", %w[aaaaa new bb]],
    "alignment test" => ["aaaaabb\e#8", %w[EEEEE] * 4]
  )
  test "a row does not continue in unrelated text" do |(input, expected)|
    feed(input)
    assert_equal expected, rewrapped
  end

  data(
    "on the screen" => "aaaaabb",
    "when the screen scrolls" => "\e[4;1Haaaaabb",
    "when a region scrolls" => "\e[1;2r\e[2;1Haaaaabb",
    "when a region below the top scrolls" => "\e[2;3r\e[3;1Haaaaabb",
    "after its start is erased" => "aaaaabb\e[2;1H\e[1K\e[1;1H",
    "below a scroll region" => "\e[1;2r\e[3;1Haaaaabb",
    "when it scrolls away later" => "aaaaabb\r\n1\r\n2\r\n3\r\n4"
  )
  test "a row stays wrapped" do |input|
    feed(input)
    assert_include (@terminal.screen.history + @terminal.screen.lines).map(&:wrapped), true
  end

  # zsh does this after every wrap of a long command.
  test "a row stays wrapped when the next one is erased from its start and printed again" do
    feed("aaaaab \r\e[Kb\rbcc")
    assert_true @terminal.screen.lines[0].wrapped
    assert_equal %w[aaaaabcc], rewrapped
  end

  test "a row that is erased from its start does not continue itself" do
    feed("aaaaabbbbbcc\e[2;1H\e[K")
    assert_equal [true, false], @terminal.screen.lines.first(2).map(&:wrapped)
  end

  # Nothing scrolls there, so the text goes on in the same row.
  data("text" => %w[abcdefg fgcde], "a wide character that does not fit" => ["abcd弁", "弁cd "],
       "a repeated character" => ["abcde\e[2b", "eecde"], "text of many rows" => %w[abcdefghijklm klmij])
  test "the last row does not continue in itself below a scroll region after" do |(text, expected)|
    feed("\e[1;2r\e[4;1H#{text}")
    row = @terminal.screen.lines.last
    assert_equal expected, row.text
    assert_equal [false, false], [row.wrapped, row.gap?]
  end

  test "text that wraps while a region scrolls is one line" do
    feed("\e[1;2r\e[2;1Haaaaabbbbbcc")
    assert_equal %w[aaaaabbbbbcc], rewrapped
  end

  data("below the cursor" => "\e[H\e[J", "above the cursor" => "\e[5C\e[1J")
  test "erasing the row of the cursor erases its images" do |erase|
    feed("#{PIXEL}#{erase}")
    assert_empty @terminal.screen.placements
  end

  data("below the cursor" => "\e[2G\e[J", "above the cursor" => "\e[1J")
  test "erasing a part of the row of the cursor keeps its images" do |erase|
    feed("#{PIXEL}#{erase}")
    assert_equal 1, @terminal.screen.placements.size
  end

  test "images on the alternate screen move with the text when it gets lower" do
    terminal = build_terminal(cols: 10, rows: 6)
    terminal.feed("\e[?1049h#{PIXEL}\e[4;1H#{PIXEL}\e[6;1H")
    terminal.resize(10, 4)
    screen = terminal.screen
    assert_equal([1], screen.placements.map { |placement| placement.row - screen.base })
  end

  test "images below a lower alternate screen are gone" do
    terminal = build_terminal(cols: 10, rows: 6)
    terminal.feed("\e[?1049h\e[6;1H#{PIXEL}\e[H")
    terminal.resize(10, 4)
    assert_empty terminal.screen.placements
  end

  data(
    "characters erased up to the end of a row" => ["aaaaabb\e[1;3H\e[9X", [false, false]],
    "characters erased inside a row" => ["aaaaabb\e[1;3H\e[2X", [true, false]],
    "deleted characters" => ["aaaaabb\e[1;3H\e[P", [false, false]],
    "blanks inserted up to the end of a row" => ["aaaaabb\e[1;3H\e[3@", [false, false]],
    "more blanks inserted than fit" => ["aaaaabb\e[1;3H\e[9@", [false, false]],
    "blanks inserted before the end of a row" => ["aaaaabb\e[1;3H\e[2@", [true, false]],
    "a wide character cut by inserted blanks" => ["aaa弁bb\e[1;3H\e[@", [true, false]]
  )
  test "a row continues only when its end is kept" do |(input, expected)|
    feed(input)
    assert_equal expected, @terminal.screen.lines.first(2).map(&:wrapped)
  end

  # -- Clearing above the cursor -------------------------------------------

  data("in its first row" => 2, "in its middle row" => 3, "in its last row" => 4)
  test "clearing above the cursor keeps the whole wrapped line with the cursor" do |row|
    terminal = build_terminal(cols: 5, rows: 6)
    terminal.feed("old\r\naaaaabbbbbcc\r\nbelow\e[#{row};3H")
    terminal.screen.clear_above_cursor
    assert_equal ["aaaaa", "bbbbb", "cc", "", "", ""], screen_text(terminal)
    assert_equal [true, true, false], terminal.screen.lines.first(3).map(&:wrapped)
    assert_equal [2, row - 2], cursor(terminal)
  end

  test "clearing above the cursor forgets the part of its line in the history" do
    terminal = build_terminal(cols: 5, rows: 2)
    terminal.feed("aaaaabbbbbcc")
    terminal.screen.clear_above_cursor
    assert_equal %w[bbbbb cc], screen_text(terminal)
    assert_empty terminal.screen.history
    assert_equal [2, 1], cursor(terminal)
  end

  data("in the line" => ["\e[3;2H", ["aaaaa", "bXb", "", ""]],
       "above the line" => ["\e[1;2H", ["aXaaa", "bbb", "", ""]])
  test "clearing above the cursor moves the saved cursor" do |(position, expected)|
    feed("old\r\naaaaabbb#{position}\e7\e[3;4H")
    @terminal.screen.clear_above_cursor
    feed("\e8X")
    assert_equal expected, screen_text(@terminal)
  end

  # -- Erasing the history -------------------------------------------------

  test "erasing the saved lines works on the alternate screen" do
    feed("#{PIXEL}1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @terminal.screen.scroll_viewport(2)
    feed("\e[?1049h\e[3J\e[?1049l")
    assert_empty @terminal.screen.history
    assert_empty @terminal.screen.placements
    assert_equal 0, @terminal.screen.scroll_offset
    assert_equal %w[3 4 5 6], screen_text(@terminal)
  end

  data("narrow" => 4, "wide" => 8)
  test "a row of the alternate screen ends where a resize cuts or extends it" do |cols|
    feed("\e[?1049haaaaabb")
    @terminal.resize(cols, 4)
    assert_false @terminal.screen.lines[0].wrapped
  end

  # -- Rows that appear at the bottom --------------------------------------

  data("text that wraps" => "\e[4;5H\e[44mab", "a wide character that wraps" => "\e[4;5H\e[44m弁",
       "a repeated character" => "\e[4;5H\e[44ma\e[b", "a line feed" => "\e[4;1H\e[44m\n")
  test "a new row has the background of the program after" do |input|
    feed(input)
    assert_equal 4, style_at(@terminal, 4, 3).bg
  end
end
