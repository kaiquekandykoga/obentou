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
end
