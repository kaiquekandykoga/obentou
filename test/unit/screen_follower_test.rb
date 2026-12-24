# frozen_string_literal: true

require "test_helper"

# A follower of the screen, such as the selection, learns where rows go.
class ScreenFollowerTest < Test::Unit::TestCase
  include TerminalHelpers

  class Follower
    attr_reader :positions, :moves

    def initialize(positions)
      @positions = positions
      @moves = 0
    end

    def move
      @moves += 1
      @positions = @positions.map { |position| position && yield(position) }
    end
  end

  setup { @terminal = build_terminal(cols: 10, rows: 6) }

  def feed(text) = @terminal.feed(text)
  def screen = @terminal.screen

  # Follows a position in every row, below a history of four rows.
  def follow(input = "")
    feed("#{"\n" * 9}\e[H#{("a".."f").map { |name| "\e[2K#{name}\r\n" }.join.chomp}")
    screen.follower = @follower = Follower.new((0..5).map { |row| [screen.base + row, row] })
    feed(input)
    @follower.positions
  end

  data(
    "a region at the top" => ["\e[1;5r\e[5;1H\n\n", "abcdef"],
    "a region at the top that scrolls" => ["\e[1;3r\e[2S", "abcdef"],
    "a region that starts lower" => ["\e[3;6r\e[6;1H\n\n", "ab__ef"],
    "a region in the middle" => ["\e[2;4r\e[S", "a_cdef"],
    "a region that scrolls down" => ["\e[2;4r\e[T", "abc_ef"],
    "a region that scrolls more than it has" => ["\e[2;4r\e[9S", "a___ef"],
    "the screen that scrolls down" => ["\e[2T", "abcd__"],
    "a reverse line feed" => ["\e[H\eM", "abcde_"],
    "lines inserted" => ["\e[3;1H\e[2L", "abcd__"],
    "lines inserted in a region" => ["\e[1;4r\e[3;1H\e[L", "abc_ef"],
    "lines deleted" => ["\e[3;1H\e[2M", "ab__ef"],
    "the first line deleted" => ["\e[H\e[M", "_bcdef"],
    "a wrap in a region" => ["\e[2;4r\e[4;10Hxy", "a_cdef"]
  )
  test "a follower stays on its text after" do |(input, expected)|
    names = follow(input).map.with_index do |position, index|
      next "_" unless position

      assert_equal index, position[1]
      screen.line_at(position[0]).text[0]
    end
    assert_equal expected, names.join
  end

  data("the screen" => "\e[6;1H\n\n\e[3S", "text in it" => "\e[H\e[2Jx\e[2;1H\e[K",
       "a line feed outside of the region" => "\e[2;3r\e[6;1H\n", "a full region" => "\e[1;6r\e[6;1H\n",
       "no lines" => "\e[2;3r\e[5;1H\e[L\e[M")
  test "a follower hears nothing when no row moves away from its number:" do |input|
    follow(input)
    assert_equal 0, @follower.moves
  end

  test "a position that did not move is the same object" do
    follow
    before = @follower.positions
    feed("\e[4;6r\e[S")
    [0, 1, 2].each { |row| assert_same before[row], @follower.positions[row] }
  end

  test "a screen can lose its follower" do
    follow
    screen.follower = nil
    feed("\e[2;4r\e[S\e[1;4r\e[S")
    assert_equal 0, @follower.moves
  end

  test "the other screen does not move a follower" do
    follow("\e[?1049h\e[2;4r\e[S\e[?1049l")
    assert_equal 0, @follower.moves
  end
end
