# frozen_string_literal: true

require "test_helper"

# Text replaces the parts of sixel and iTerm2 images that it is written over.
class TerminalImageTextTest < Test::Unit::TestCase
  include TerminalHelpers

  CELL_WIDTH = 4
  CELL_HEIGHT = 6
  # 16 x 12 pixels: 4 columns and 2 rows.
  SIXEL = "\ePq#1;2;100;0;0#1!16~-!16~\e\\"
  ITERM = "\e]1337;File=inline=1:#{[Obentou::Graphics::Png.encode(16, 12, "\0" * 768)].pack("m0")}\a".freeze
  KITTY = "\e_Ga=T,f=32,s=1,v=1,c=4,r=2,q=2;AAAAAA==\e\\"
  WHOLE = %w[#### ####].freeze

  setup { @terminal = build_image_terminal }

  def build_image_terminal(**) = build_terminal(**).tap { |terminal| terminal.set_cell_size(CELL_WIDTH, CELL_HEIGHT) }
  def feed(text) = @terminal.feed(text)
  def placements = @terminal.screen.placements

  # Shows as "#" the cells of the screen that an image covers.
  def covered(terminal = @terminal)
    screen = terminal.screen
    rows = Array.new(screen.rows) { +(" " * screen.cols) }
    screen.placements.each do |placement|
      placement.rows.times do |y|
        row = placement.row - screen.base + y
        rows[row][placement.col, placement.cols] = "#" * placement.cols if row.between?(0, screen.rows - 1)
      end
    end
    rows.map(&:rstrip)
  end

  data("sixel" => SIXEL, "iTerm2" => ITERM)
  test "text takes its cells out of an image" do |image|
    feed("#{image}\e[1;2Hab")
    assert_equal ["#  #", "####", "", ""], covered
    sources = placements.map { |placement| [placement.row, placement.col, placement.source.map(&:round)] }
    assert_equal [[0, 0, [0, 0, 4, 6]], [0, 3, [12, 0, 4, 6]], [1, 0, [0, 6, 16, 6]]], sources
  end

  data("sixel" => SIXEL, "iTerm2" => ITERM)
  test "spaces over all its cells remove an image" do |image|
    feed("#{image}\e[H    \e[2;1H    ")
    assert_empty placements
  end

  test "text leaves a kitty image alone" do
    feed("\e[1;2H#{KITTY}\e[H#{SIXEL}\e[H        \e[2;1H        ")
    assert_equal [" ####", " ####"], covered.first(2)
    assert_equal([false], placements.map(&:erasable))
  end

  data(
    "text that wraps" => ["\e[1;9Habcd", ["  ##", "####"]],
    "a wide character" => ["\e[2;2H弁", ["#  #", "####"]],
    "a wide character that wraps" => ["\e[1;10H弁", ["  ##", "####"]],
    "an emoji with a variation" => ["\e[2;2H❤\uFE0F", ["#  #", "####"]],
    "a repeated character" => ["\e[2;1Ha\e[2b", ["   #", "####"]],
    "text at the right side of an image" => ["\e[2;5Habc", WHOLE],
    "text below an image" => ["\e[4;1Habc", WHOLE],
    "a mark" => ["\e[2;2H\u0301", WHOLE]
  )
  test "takes the cells that are written by" do |(text, expected)|
    [[text], text.chars].each do |chunks|
      @terminal = build_image_terminal
      feed("\e[2;1H#{SIXEL}")
      chunks.each { |chunk| feed(chunk) }
      assert_equal ["", *expected, ""], covered
    end
  end

  data(
    "the end of a row" => ["\e[2;3H\e[K", ["##", "####"]],
    "the start of a row" => ["\e[2;3H\e[1K", ["   #", "####"]],
    "a row" => ["\e[3;9H\e[2K", ["####", ""]],
    "characters" => ["\e[2;2H\e[2X", ["#  #", "####"]],
    "characters beside it" => ["\e[2;5H\e[2X", WHOLE],
    "the display below its first row" => ["\e[3;1H\e[J", ["####", ""]],
    "the display from the middle of its first row" => ["\e[2;3H\e[J", ["##", ""]],
    "the display above its second row" => ["\e[2;10H\e[1J", ["", "####"]],
    "the display up to the middle of its second row" => ["\e[3;2H\e[1J", ["", "  ##"]],
    "the display" => ["\e[2J", ["", ""]],
    "the display from the top" => ["\e[H\e[J", ["", ""]],
    "the display with the alignment test" => ["\e#8", ["", ""]]
  )
  test "takes the cells that are erased with" do |(erase, expected)|
    [SIXEL, ITERM].each do |image|
      @terminal = build_image_terminal
      feed("\e[2;1H#{image}#{erase}")
      assert_equal ["", *expected, ""], covered
    end
  end

  test "erasing the display keeps the part of an image that is in the history" do
    @terminal = build_image_terminal(history_limit: 10)
    feed("#{SIXEL}\e[4;1H\n\e[2J")
    assert_equal([[0, 1]], placements.map { |placement| [placement.row, placement.rows] })
  end

  KITTY_STAYS = KITTY.sub("q=2", "q=2,C=1").freeze

  data("from the start of its first row" => "\e[2;1H\e[J", "from its first row" => "\e[2;2H\e[J",
       "from its second row" => "\e[3;1H\e[J", "up to its first row" => "\e[2;10H\e[1J",
       "up to its second row" => "\e[3;1H\e[1J", "with the alignment test" => "\e#8")
  test "a kitty image stays when the display is erased" do |erase|
    feed("\e[2;1H#{KITTY_STAYS}#{erase}")
    assert_equal ["", *WHOLE, ""], covered
  end

  data("all of it" => "\e[2J", "from the top" => "\e[H\e[J")
  test "a kitty image goes when the display is erased" do |erase|
    feed("\e[2;1H#{KITTY_STAYS}#{erase}")
    assert_empty placements
  end

  IMAGES = { "sixel" => SIXEL, "iTerm2" => ITERM, "kitty" => KITTY_STAYS }.freeze

  data(IMAGES)
  test "a scroll region cuts the rows of an image that leave it" do |image|
    @terminal = build_image_terminal(rows: 6)
    feed("\e[2;5r\e[2;1H#{image}\e[S")
    assert_equal ["", "####", "", "", "", ""], covered
    assert_equal([6, 6], placements[0].source.values_at(1, 3).map(&:round)) unless image == KITTY_STAYS
    feed("\e[3T")
    assert_equal ["", "", "", "", "####", ""], covered
    feed("\e[T")
    assert_empty placements
  end

  data(IMAGES)
  test "an image is cut at the lower margin" do |image|
    @terminal = build_image_terminal(rows: 6)
    feed("\e[2;5r\e[2;1H#{image}\e[3T")
    assert_equal ["", "", "", "", "####", ""], covered
  end

  data(IMAGES)
  test "inserted and deleted lines cut an image" do |image|
    @terminal = build_image_terminal(rows: 6)
    feed("\e[2;1H#{image}\e[2;1H\e[M")
    assert_equal ["", "####", "", "", "", ""], covered
    feed("\e[2;1H\e[4L")
    assert_equal ["", "", "", "", "", "####"], covered
  end

  data("sixel" => [SIXEL, ["", "####", "", "####", ""]], "kitty" => [KITTY_STAYS, ["", *WHOLE, "", ""]])
  test "an image that reaches into a scroll region moves with its text" do |(image, expected)|
    @terminal = build_image_terminal(rows: 5)
    feed("\e[2;1H#{image}\e[3;5r\e[T")
    assert_equal expected, covered
  end

  test "the part of an image that is below a scroll region stays" do
    @terminal = build_image_terminal(rows: 6)
    feed("\e[3;1H#{SIXEL}\e[2;3r\e[T")
    assert_equal ["", "", "", "####", "", ""], covered
  end

  data(IMAGES)
  test "an image at the lower margin scrolls the region" do |image|
    @terminal = build_image_terminal(rows: 5)
    feed("\e[2;4r\e[4;1H#{image.sub(",C=1", "")}")
    assert_equal ["", "", *WHOLE, ""], covered
  end

  test "text that is inserted takes only its own cells" do
    feed("abc\e[H#{SIXEL}\e[4h\e[1;2Hx")
    assert_equal ["# ##", "####"], covered.first(2)
    feed("\e[1;3H弁")
    assert_equal ["#", "####"], covered.first(2)
  end

  data("long text" => "abcdefgh", "one character" => "a", "wide character" => "弁")
  test "without automatic wrapping, text takes the last columns" do |text|
    feed("\e[1;7H#{SIXEL}\e[?7l\e[1;10H#{text}")
    assert_equal [text == "弁" ? "      ##" : "      ###", "      ####"], covered.first(2)
  end

  test "a character that becomes wide at the right edge gives the last column back" do
    [["a❤\uFE0F"], %W[a❤ \uFE0F], %W[a ❤ \uFE0F], %W[a ❤ \u0301 \uFE0F]].each do |chunks|
      terminal = build_image_terminal
      terminal.feed("\e[1;7H#{SIXEL}\e[3;1H#{SIXEL}\e[1;9H")
      chunks.each { |chunk| terminal.feed(chunk) }
      assert_equal ["      ## #", "      ####", "####", "####"], covered(terminal), chunks.inspect
      assert_equal "❤\uFE0F", screen_text(terminal)[1].delete("\u0301"), chunks.inspect
    end
  end

  test "an image that is gone does not come back with a character that becomes wide" do
    feed("\e[1;7H#{SIXEL}\e[1;10Ha\e[2J\e[1;10H❤")
    feed("\uFE0F")
    assert_empty placements
  end

  test "forgets the part of an image that lies above the history" do
    @terminal = build_image_terminal(rows: 1, history_limit: 0)
    feed("#{SIXEL}\e[Habcd")
    assert_empty placements
  end

  test "text finds an image that scrolled" do
    feed("\e[3;1H#{SIXEL}\e[4;1H\n\e[2;1Hab")
    assert_equal ["", "  ##", "####", ""], covered
  end

  test "the pieces take the place of their image in the drawing order" do
    feed("#{SIXEL}\e[3;1H#{SIXEL}\e[1;6H#{KITTY}\e[1;2Ha")
    corners = placements.map { |placement| [placement.row, placement.col] }
    assert_equal [[0, 0], [0, 2], [1, 0], [2, 0], [0, 5]], corners
  end

  test "an image cannot be cut into too many pieces" do
    limit = Obentou::Screen::PLACEMENT_COUNT_LIMIT
    assert_equal Obentou::Terminal::GraphicsProtocols::PLACEMENT_COUNT_LIMIT, limit
    @terminal = build_image_terminal(cols: 100, rows: 60)
    feed("\ePq\"1;1;400;360#1;2;100;0;0#1~\e\\")
    assert_equal ["#" * 100], covered.uniq
    60.times { |y| 50.times { |x| feed("\e[#{y + 1};#{(x * 2) + 1}H ") } }
    assert_equal limit, placements.size
  end
end
