# frozen_string_literal: true

require "test_helper"

class KittyDeleteTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @terminal = build_terminal(cols: 10, rows: 4, history_limit: 100)
    @terminal.set_cell_size(10, 20)
  end

  def kitty(control, payload = "")
    @terminal.feed("\e_G#{control};#{[payload].pack("m0")}\e\\")
  end

  # Shows an image of one column in the last row, and scrolls it up.
  def show_image(rows:, scrolled:, col: 1)
    @terminal.feed("\e[4;#{col}H")
    kitty("a=T,f=24,s=1,v=1,i=1,C=1,r=#{rows},c=1,q=2", "abc")
    @terminal.feed("\r\n" * scrolled)
  end

  def shown? = @terminal.screen.placements.any?
  def stored? = !@terminal.images[1].nil?

  # The letter of a target is in upper case to delete the data too.
  def assert_deletes_nothing(keys)
    [keys, keys.sub(/(?<=d=)./, &:upcase)].each do |target|
      kitty("a=d,#{target}")
      assert_equal [true, true], [shown?, stored?], target
    end
  end

  NO_CELL = ["d=y", "d=y,y=0", "d=y,y=-1", "d=x", "d=x,x=0", "d=p", "d=p,x=1", "d=p,x=1,y=0", "d=p,y=1", "d=p,x=0,y=1",
             "d=q", "d=q,x=1", "d=q,x=1,y=0", "d=q,y=1"].freeze

  data(NO_CELL.to_h { |keys| [keys, keys] })
  test "a missing or zero coordinate deletes nothing from the history" do |keys|
    show_image(rows: 1, scrolled: 4)
    assert_equal 1, @terminal.screen.base - @terminal.screen.placements.first.row
    assert_deletes_nothing(keys)
  end

  data(NO_CELL.to_h { |keys| [keys, keys] })
  test "a missing or zero coordinate deletes nothing from the screen" do |keys|
    show_image(rows: 1, scrolled: 3)
    assert_deletes_nothing(keys)
  end

  data("row" => ["y=2", "y=1", "y"], "column" => ["x=2", "x=3", "x"], "cell" => ["x=2,y=1", "x=3,y=1", "p"],
       "cell of another row" => ["x=3,y=2", "x=3,y=1", "p"], "cell and z" => ["x=3,y=2", "x=3,y=1", "q"])
  test "coordinates count from 1" do |(other, own, target)|
    [target, target.upcase].each do |letter|
      show_image(rows: 1, scrolled: 3, col: 3)
      kitty("a=d,d=#{letter},#{other}")
      assert_true shown?
      kitty("a=d,d=#{letter},#{own}")
      assert_equal [false, letter == target], [shown?, stored?]
    end
  end

  data("row" => "d=y,y=1", "column" => "d=x,x=1", "cell" => "d=p,x=1,y=1", "cell and z" => "d=q,x=1,y=1")
  test "deletes an image that begins in the history and reaches onto the screen" do |keys|
    show_image(rows: 2, scrolled: 4)
    assert_operator @terminal.screen.placements.first.row, :<, @terminal.screen.base
    kitty("a=d,#{keys}")
    assert_false shown?
  end

  IMAGE_OF_TEXT = {
    "sixel" => "\ePq#1~\e\\",
    "iTerm2" => "\e]1337;File=inline=1:#{[Obentou::Graphics::Png.encode(1, 1, "\0" * 4)].pack("m0")}\a"
  }.freeze
  TARGETS = ["", ",d=a", ",d=i", ",d=i,i=1", ",d=n", ",d=n,I=1", ",d=r,x=0,y=9", ",d=c", ",d=p,x=1,y=1",
             ",d=q,x=1,y=1", ",d=x,x=1", ",d=y,y=1", ",d=z", ",d=z,z=0"].freeze

  data(IMAGE_OF_TEXT)
  test "leaves the images that belong to the text" do |image|
    [*TARGETS, *TARGETS.map { |keys| keys.sub(/(?<=d=)./, &:upcase) }].each do |keys|
      @terminal.feed("\ec#{image}\e[H")
      kitty("a=d#{keys}")
      assert_equal [true], @terminal.screen.placements.map(&:erasable), "a=d#{keys}"
    end
  end

  data(IMAGE_OF_TEXT)
  test "deletes only the image of the protocol from a cell with both" do |image|
    @terminal.feed("#{image}\e[H")
    kitty("a=T,f=24,s=1,v=1,i=1,q=2", "abc")
    assert_equal [true, false], @terminal.screen.placements.map(&:erasable)
    kitty("a=d,d=P,x=1,y=1")
    assert_equal [true], @terminal.screen.placements.map(&:erasable)
    assert_false stored?
  end
end
