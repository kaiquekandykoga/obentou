# frozen_string_literal: true

require "test_helper"

# Images that begin or end at the right edge, on a screen of 10x6 cells.
class ImageEdgeTest < Test::Unit::TestCase
  include TerminalHelpers

  PROTOCOLS = { "kitty" => :kitty, "iTerm2" => :iterm, "sixel" => :sixel }.freeze
  FULL_ROW = "0123456789"

  setup do
    @terminal = build_terminal(cols: 10, rows: 6)
    @terminal.set_cell_size(10, 20)
  end

  # Shows an image that covers so many cells.
  def show(protocol, cols, rows, stay: false)
    width = cols * 10
    height = rows * 20
    case protocol
    when :kitty then kitty("a=T,f=24,s=#{width},v=#{height},q=2,C=#{stay ? 1 : 0}", "abc" * (width * height))
    when :iterm then iterm(png(width, height), "doNotMoveCursor=#{stay ? 1 : 0}")
    when :sixel then @terminal.feed("\ePq#1#{["!#{width}~"].cycle.first(height / 6).join("-")}\e\\")
    end
  end

  def kitty(control, payload) = @terminal.feed("\e_G#{control};#{[payload].pack("m0")}\e\\")
  def iterm(file, options = "") = @terminal.feed("\e]1337;File=inline=1;#{options}:#{[file].pack("m0")}\a")
  def png(width, height) = Obentou::Graphics::Png.encode(width, height, "\0" * (width * height * 4))
  def screen = @terminal.screen

  # Column, row on the screen, columns and rows.
  def places
    screen.placements.map { |image| [image.col, image.row - screen.base, image.cols, image.rows] }
  end

  def state = [*cursor(@terminal), screen.pending_wrap]
  def filled_rows = screen_text(@terminal).each_with_index.reject { |text, _| text.empty? }

  # Sixel leaves the cursor below the start of the image.
  data(PROTOCOLS.except("sixel"))
  test "text after an image at the edge starts below it" do |protocol|
    @terminal.feed("\e[1;5H")
    show(protocol, 6, 2)
    assert_equal [9, 1, true], state
    @terminal.feed("ab")
    assert_equal [["ab", 2]], filled_rows
    assert_equal [[4, 0, 6, 2]], places
  end

  data(PROTOCOLS.except("sixel"))
  test "text after an image that reaches over the edge starts below it" do |protocol|
    @terminal.feed("\e[1;5H")
    show(protocol, 8, 2)
    @terminal.feed("ab")
    assert_equal [["ab", 2]], filled_rows
    assert_equal [[4, 0, 8, 2]], places
  end

  data(PROTOCOLS.except("sixel"))
  test "a new line after an image at the edge leaves no empty row" do |protocol|
    show(protocol, 10, 2)
    @terminal.feed("\r\n")
    assert_equal [0, 2, false], state
  end

  data(PROTOCOLS.except("sixel"))
  test "text after an image that ends before the edge goes on beside it" do |protocol|
    @terminal.feed("\e[1;5H")
    show(protocol, 5, 2)
    assert_equal [9, 1, false], state
    @terminal.feed("a")
    assert_equal [["#{" " * 9}a", 1]], filled_rows
    assert_equal [[4, 0, 5, 2]], places
  end

  data(PROTOCOLS.except("sixel"))
  test "without autowrap the cursor stays on the last column after an image" do |protocol|
    @terminal.feed("\e[?7l\e[1;5H")
    show(protocol, 6, 2)
    assert_equal [9, 1, false], state
  end

  data(PROTOCOLS.except("sixel"))
  test "text after an image at the edge of the last row scrolls" do |protocol|
    @terminal.feed("\e[6;5H")
    show(protocol, 6, 2)
    assert_equal [[[4, 4, 6, 2]], [9, 5, true]], [places, state]
    @terminal.feed("a")
    assert_equal [[[4, 3, 6, 2]], [["a", 5]]], [places, filled_rows]
  end

  data(PROTOCOLS.except("sixel"))
  test "text after an image at the edge scrolls only the scroll region" do |protocol|
    @terminal.feed("\e[1;1Htop\e[6;1Hend\e[2;5r\e[5;5H")
    show(protocol, 6, 2)
    @terminal.feed("a")
    assert_equal [[[4, 2, 6, 2]], [["top", 0], ["a", 4], ["end", 5]]], [places, filled_rows]
  end

  test "sixel leaves the cursor below the start of an image at the edge" do
    @terminal.feed("\e[1;5H")
    show(:sixel, 6, 2)
    assert_equal [4, 1, false], state
  end

  data(PROTOCOLS)
  test "an image after a full row starts on the next one" do |protocol|
    @terminal.feed(FULL_ROW)
    show(protocol, 3, 1)
    assert_equal [[[0, 1, 3, 1]], [[FULL_ROW, 0]]], [places, filled_rows]
    assert_equal [protocol == :sixel ? 0 : 3, 1, false], state
  end

  data(PROTOCOLS.except("sixel"))
  test "an image after another one at the edge starts below it" do |protocol|
    show(protocol, 10, 2)
    show(protocol, 3, 1)
    assert_equal [[0, 0, 10, 2], [0, 2, 3, 1]], places
  end

  data(PROTOCOLS)
  test "an image after a full last row scrolls, with the background of the program" do |protocol|
    @terminal.feed("\e[44m\e[6;1H#{FULL_ROW}")
    show(protocol, 3, 1)
    assert_equal [[[0, 5, 3, 1]], [[FULL_ROW, 4]]], [places, filled_rows]
    assert_equal style_at(@terminal, 0, 4).bg, style_at(@terminal, 5, 5).bg
  end

  data(PROTOCOLS)
  test "an image after a full row scrolls only the scroll region" do |protocol|
    @terminal.feed("\e[1;1Htop\e[6;1Hend\e[2;5r\e[5;1H#{FULL_ROW}")
    show(protocol, 3, 1)
    assert_equal [[[0, 4, 3, 1]], [["top", 0], [FULL_ROW, 3], ["end", 5]]], [places, filled_rows]
  end

  data(PROTOCOLS)
  test "without autowrap an image after a full row starts at its last column" do |protocol|
    @terminal.feed("\e[?7l#{FULL_ROW}")
    show(protocol, 3, 1)
    assert_equal [[[9, 0, 3, 1]], [9, 0, false]], [places, state]
  end

  data(PROTOCOLS.except("sixel"))
  test "an image that does not move the cursor leaves the wrap pending" do |protocol|
    @terminal.feed(FULL_ROW)
    show(protocol, 1, 1, stay: true)
    assert_equal [[[9, 0, 1, 1]], [9, 0, true]], [places, state]
  end

  test "a command that shows nothing leaves the wrap pending" do
    @terminal.feed("\e[6;1H#{FULL_ROW}")
    kitty("a=T,f=24,s=10,v=10", "abc") # too little data
    kitty("a=T,f=24,s=1,v=1,x=5", "abc") # a part outside of the image
    kitty("a=t,f=24,s=1,v=1,i=1", "abc")
    kitty("a=q,f=24,s=1,v=1,i=2", "abc")
    kitty("a=p,i=9", "")
    iterm("damaged")
    iterm(png(1, 1), "inline=0")
    @terminal.feed("\ePq\e\\")
    assert_equal [[], [9, 5, true], [[FULL_ROW, 5]]], [places, state, filled_rows]
  end
end
