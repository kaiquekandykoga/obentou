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

  # 16 x 24 pixels: 4 columns and 4 rows.
  TALL_SIXEL = "\ePq#1;2;100;0;0#{["#1!16~"] * 4 * "-"}\e\\".freeze
  TALL_KITTY = KITTY_STAYS.sub("r=2", "r=4").freeze

  # Which row of an image each row of the screen shows.
  def shown_rows
    placements.each_with_object(Array.new(@terminal.rows)) do |placement, shown|
      first = placement.source ? (placement.source[1] / CELL_HEIGHT).round : 0
      placement.rows.times do |index|
        row = placement.row - @terminal.screen.base + index
        next unless row.between?(0, shown.size - 1)

        assert_nil shown[row], "images over each other"
        shown[row] = first + index
      end
    end
  end

  # The image is on the rows 2 to 5 of 6.
  data(
    "a line feed at the top" => ["\e[1;3r\e[3;1H\n", [0, 1, nil, 2, 3, nil]],
    "a scroll at the top" => ["\e[1;3r\e[S", [0, 1, nil, 2, 3, nil]],
    "a longer scroll at the top" => ["\e[1;3r\e[2S", [1, nil, nil, 2, 3, nil]],
    "deleted lines at the top" => ["\e[1;3r\e[1;1H\e[M", [0, 1, nil, 2, 3, nil]],
    "a scroll at the top over all its rows" => ["\e[1;5r\e[S", [0, 1, 2, 3, nil, nil]],
    "a scroll at the top over its first row" => ["\e[1;2r\e[S", [0, nil, 1, 2, 3, nil]],
    "a line feed in the middle" => ["\e[3;4r\e[4;1H\n", [nil, 0, 2, nil, 3, nil]],
    "a scroll in the middle" => ["\e[3;4r\e[S", [nil, 0, 2, nil, 3, nil]],
    "a scroll in the middle of all lines" => ["\e[3;4r\e[99S", [nil, 0, nil, nil, 3, nil]],
    "deleted lines in the middle" => ["\e[3;4r\e[3;1H\e[M", [nil, 0, 2, nil, 3, nil]],
    "a scroll over the lower margin" => ["\e[2;3r\e[S", [nil, 1, nil, 2, 3, nil]],
    "a line feed at the bottom" => ["\e[4;6r\e[6;1H\n", [nil, 0, 1, 3, nil, nil]],
    "a scroll at the bottom" => ["\e[4;6r\e[S", [nil, 0, 1, 3, nil, nil]],
    "deleted lines at the bottom" => ["\e[4;6r\e[4;1H\e[M", [nil, 0, 1, 3, nil, nil]],
    "a scroll down at the top" => ["\e[1;3r\e[T", [nil, nil, 0, 2, 3, nil]],
    "inserted lines at the top" => ["\e[1;3r\e[1;1H\e[L", [nil, nil, 0, 2, 3, nil]],
    "a scroll down in the middle" => ["\e[3;4r\e[T", [nil, 0, nil, 1, 3, nil]],
    "inserted lines in the middle" => ["\e[3;4r\e[3;1H\e[L", [nil, 0, nil, 1, 3, nil]],
    "a scroll down at the bottom" => ["\e[4;6r\e[T", [nil, 0, 1, nil, 2, 3]]
  )
  test "the rows of an image stay or move like text with" do |(text, expected)|
    [[text], text.chars].each do |chunks|
      @terminal = build_image_terminal(rows: 6)
      feed("\e[2;1H#{TALL_SIXEL}")
      chunks.each { |chunk| feed(chunk) }
      assert_equal expected, shown_rows
    end
  end

  test "the rows of an image that leave a region at the top go to the history" do
    @terminal = build_image_terminal(rows: 6)
    feed("\e[2;1H#{TALL_SIXEL}\e[1;3r\e[2S")
    pieces = placements.map { |placement| [placement.row - @terminal.screen.base, placement.rows] }
    assert_equal [[-1, 2], [3, 2]], pieces.sort
  end

  data("at the top" => ["1;3", ["####"] * 4], "in the middle" => ["3;4", ["", *["####"] * 4]],
       "over its lower rows" => ["1;5", ["####"] * 4])
  test "a kitty image stays whole when a region scrolls" do |(region, expected)|
    @terminal = build_image_terminal(rows: 6)
    feed("\e[2;1H#{TALL_KITTY}\e[#{region}r\e[S")
    assert_equal expected, covered.first(expected.size)
    assert_equal([4], placements.map(&:rows))
  end

  test "a region at the top cannot cut images into too many pieces" do
    @terminal = build_image_terminal(cols: 600, rows: 4)
    600.times { |x| feed("\e[2;#{x + 1}H\ePq#1~-~\e\\") }
    assert_equal 600, placements.size
    feed("\e[1;2r\e[S")
    assert_equal Obentou::Screen::PLACEMENT_COUNT_LIMIT, placements.size
  end

  test "text that is inserted takes only its own cells" do
    feed("abc\e[H#{SIXEL}\e[4h\e[1;2Hx")
    assert_equal ["# ##", "####"], covered.first(2)
    feed("\e[1;3H弁")
    assert_equal ["#", "####"], covered.first(2)
  end

  # As in xterm, only what draws or clears cells cuts an image. Inserting and
  # deleting characters moves the text, but never the image: this is no bug.
  data("sixel" => SIXEL, "iTerm2" => ITERM)
  test "an image stays where it is when characters are inserted and deleted" do |image|
    ["\e[1;1H\e[3@", "\e[1;1H\e[3P", "\e[1;5H\e[2@", "\e[1;5H\e[99P"].each do |edit|
      @terminal = build_image_terminal
      feed("\e[1;4H#{image}#{edit}")
      assert_equal ["   ####", "   ####"], covered.first(2), edit.inspect
      assert_equal 1, placements.size
    end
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

  data("erasing" => "\e[H\e[J", "erasing selectively" => "\e[H\e[?J", "the alignment test" => "\e#8",
       "inserting lines" => "\e[H\e[9L", "deleting lines" => "\e[H\e[9M", "text" => "\e[H#{" " * 40}")
  test "an image that comes after something that found none goes with" do |change|
    IMAGES.each_value do |image|
      next if image == KITTY_STAYS && change.end_with?(" ")

      feed("\e[3;7H#{image}#{change * 2}\e[2;3H#{image}#{change}")
      expected = image == KITTY_STAYS && change == "\e#8" ? 2 : 0
      assert_equal expected, placements.size
      feed("\e[2J")
    end
  end

  test "many pieces do not make a flood slow that leaves them alone" do
    ["\e[J", "\x1A", "\e[L", "\e[M", "\e#8", "\e[60H\n"].each do |sequence|
      [0, 60].each do |scrolled|
        @terminal = build_image_terminal(cols: 100, rows: 60)
        feed("\ePq\"1;1;400;360#1;2;100;0;0#1~\e\\")
        feed((39..60).map { |y| "\e[#{y}H#{" \e[C" * 50}" }.join)
        assert_equal Obentou::Screen::PLACEMENT_COUNT_LIMIT, placements.size
        feed("\e[60;50H#{"\n" * scrolled}")
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        feed(sequence * (16_384 / sequence.bytesize))
        assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 0.6, [sequence, scrolled].inspect
      end
    end
  end
end
