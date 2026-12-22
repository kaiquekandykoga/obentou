# frozen_string_literal: true

require "test_helper"

class KittyTransferTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal(cols: 20, rows: 10) }

  def kitty(control, payload = "")
    @terminal.feed("\e_G#{control};#{[payload].pack("m0")}\e\\")
  end

  def placements = @terminal.screen.placements
  def shown_ids = placements.map { |placement| placement.image.id }

  # -- Unfinished transfers ----------------------------------------------

  test "a new image drops the unfinished one" do
    kitty("a=T,f=24,s=2,v=2,m=1", "abc")
    kitty("a=T,f=24,s=1,v=1,i=7", "xyz")
    assert_equal "\e_Gi=7;OK\e\\", @replies
    assert_equal(["xyz"], placements.map { |placement| placement.image.pixels })
  end

  test "a new image in chunks drops the unfinished one" do
    kitty("a=T,f=24,s=2,v=2,m=1", "abc")
    kitty("a=T,f=24,s=2,v=1,i=7,m=1", "uvw")
    kitty("m=0", "xyz")
    assert_equal "\e_Gi=7;OK\e\\", @replies
    assert_equal(["uvwxyz"], placements.map { |placement| placement.image.pixels })
  end

  data("delete" => ["a=d", "", []], "show" => ["a=p,i=1,p=2", "\e_Gi=1,p=2;OK\e\\", [1, 1]],
       "query" => ["a=q,f=24,s=1,v=1,i=9", "\e_Gi=9;OK\e\\", [1]])
  test "another command drops the unfinished image" do |(control, answer, ids)|
    kitty("a=T,f=24,s=1,v=1,i=1,q=2", "abc")
    kitty("a=T,f=24,s=2,v=2,i=5,m=1", "abc")
    kitty(control, "abc")
    assert_equal answer, @replies
    assert_equal ids, shown_ids
    kitty("m=0", "abc" * 3)
    assert_nil @terminal.images[5]
  end

  test "a chunk can say again how quiet the terminal is" do
    kitty("a=T,f=24,s=2,v=1,i=1,q=1,m=1", "abc")
    kitty("q=1,m=0", "xyz")
    assert_equal ["abcxyz", ""], [placements.first&.image&.pixels, @replies]
  end

  test "chunks can repeat all keys of the first one" do
    %w[abc def ghi].each_with_index { |part, index| kitty("a=T,f=24,s=3,v=1,i=1,m=#{index == 2 ? 0 : 1}", part) }
    assert_equal ["abcdefghi", "\e_Gi=1;OK\e\\"], [placements.first&.image&.pixels, @replies]
  end

  test "the same image can be sent again after it was interrupted" do
    2.times { kitty("a=T,f=24,s=3,v=1,i=1,m=1", "abc") }
    kitty("m=1", "def")
    kitty("m=0", "ghi")
    assert_equal ["abcdefghi", "\e_Gi=1;OK\e\\"], [placements.first&.image&.pixels, @replies]
  end

  test "answers only once to an animation frame in chunks, which all have an action" do
    kitty("a=f,f=24,s=2,v=1,i=1,m=1", "abc")
    kitty("a=f,m=1", "def")
    kitty("a=f,m=0", "ghi")
    assert_equal 1, @replies.scan("\e_G").size
    assert_match(/\A\e_Gi=1;EINVAL/, @replies)
  end

  # -- Image numbers -----------------------------------------------------

  test "shows the older image with a number after the newest one was deleted" do
    kitty("a=t,f=24,s=1,v=1,I=5", "old")
    kitty("a=t,f=24,s=1,v=1,I=5", "new")
    kitty("a=d,d=N,I=5")
    @replies.clear
    kitty("a=p,I=5")
    assert_match(/I=5;OK/, @replies)
    assert_equal "old", placements.first.image.pixels
  end

  # -- Two screens -------------------------------------------------------

  data("by id" => "d=I,i=3", "by number" => "d=N,I=5", "all" => "d=A")
  test "keeps the data of a deleted image that the other screen still shows" do |target|
    kitty("a=T,f=24,s=1,v=1,#{target.include?("I=5") ? "I=5" : "i=3"}", "abc")
    id = shown_ids.first
    @terminal.feed("\e[?1049h")
    kitty("a=p,i=#{id}")
    kitty("a=d,#{target}")
    assert_empty placements
    assert_not_nil @terminal.images[id]
    @terminal.feed("\e[?1049l")
    assert_equal [id], shown_ids
    kitty("a=d,#{target}")
    assert_empty placements
    assert_nil @terminal.images[id]
  end

  data("shown first" => ["", "\e[?1049h"], "alternate first" => ["\e[?47h", "\e[?47l"])
  test "a new image removes the old one with its id from both screens" do |(first, second)|
    @terminal.feed(first)
    kitty("a=T,f=24,s=1,v=1,i=3", "old")
    kitty("a=T,f=24,s=1,v=1,i=4", "abc")
    old_screen = @terminal.screen
    @terminal.feed(second)
    assert_not_same old_screen, @terminal.screen
    kitty("a=t,f=24,s=1,v=1,i=3", "new")
    assert_equal([4], old_screen.placements.map { |placement| placement.image.id })
  end
end
