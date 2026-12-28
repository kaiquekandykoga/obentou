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

  data("id" => ["i=5", /\A\e_Gi=5;OK\e\\\z/], "number" => ["I=5", /\A\e_G[^;]*I=5;OK\e\\\z/])
  test "chunks can repeat only the id of the transfer" do |(id, answer)|
    kitty("a=T,f=24,s=3,v=1,#{id},m=1", "abc")
    kitty("#{id},m=1", "abc")
    kitty("#{id},q=0,m=0", "ghi")
    assert_equal(["abcabcghi"], placements.map { |placement| placement.image.pixels })
    assert_match answer, @replies
  end

  data("with the action" => "a=f,i=1", "without the action" => "i=1")
  test "chunks of an animation frame can repeat the id" do |control|
    kitty("a=f,f=24,s=2,v=1,i=1,q=2,m=1", "abc")
    kitty("#{control},m=1", "def")
    kitty("#{control},m=0", "ghi")
    assert_empty @replies, "the frame is not quiet any more, so its first chunk was lost"
  end

  data("another id" => ["i=5", "i=6"], "another number" => ["I=5", "I=6"], "a number for an id" => ["i=5", "I=5"],
       "an id for no id" => ["q=0", "i=5"], "a frame for an image" => ["i=5", "a=f,i=5"],
       "the id and a size" => ["i=5", "i=5,s=2"])
  test "a chunk with other keys than the id of the transfer interrupts it" do |(first, second)|
    kitty("a=T,f=24,s=2,v=1,#{first},m=1", "abc")
    kitty("#{second},m=0", "xyz")
    assert_match(/;EINVAL/, @replies)
    kitty("m=0", "xyz")
    assert_empty placements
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

  data("OK" => ["q=1", "xyz", ""], "failure" => ["q=2", "", ""], "failure with q=1" => ["q=1", "", /;EINVAL/])
  test "the last chunk can make the terminal quiet" do |(quiet, rest, answer)|
    kitty("a=T,f=24,s=2,v=1,i=1,m=1", "abc")
    kitty("m=0,#{quiet}", rest)
    assert_match(answer.is_a?(String) ? /\A#{answer}\z/ : answer, @replies)
  end

  test "a chunk does not make a quiet transfer loud" do
    kitty("a=T,f=24,s=2,v=1,i=1,q=2,m=1", "abc")
    kitty("m=0,q=0", "xyz")
    assert_equal ["abcxyz", ""], [placements.first&.image&.pixels, @replies]
  end

  # -- Transfers that fail -----------------------------------------------

  data("not enough data" => "a=T,f=24,s=9,v=9", "unknown data" => "a=t,f=100", "no file" => "a=t,f=24,s=1,v=1,t=f")
  test "the old image is gone when the new one for its id is damaged" do |control|
    kitty("a=T,f=24,s=1,v=1,i=1,q=2", "old")
    kitty("a=T,f=24,s=1,v=1,i=2,q=2", "abc")
    kitty("#{control},i=1", "/no")
    assert_equal [2], shown_ids
    @replies.clear
    kitty("a=p,i=1")
    assert_match(/\A\e_Gi=1;ENOENT/, @replies)
  end

  test "a query that fails keeps the image with its id" do
    kitty("a=T,f=24,s=1,v=1,i=1,q=2", "old")
    kitty("a=q,f=24,s=9,v=9,i=1", "abc")
    assert_match(/i=1;EINVAL/, @replies)
    assert_equal [1], shown_ids
    assert_equal "old", @terminal.images[1].pixels
  end

  test "refuses an unknown compression" do
    kitty("a=T,f=24,s=1,v=1,i=1,o=g", "abc")
    assert_match(/\A\e_Gi=1;EINVAL:.*compression/, @replies)
    assert_empty placements
  end

  # A few thousand bytes can become very many.
  test "decompresses only as much as the image needs" do
    kitty("a=T,f=24,s=1,v=1,i=1,o=z", Zlib.deflate("abc#{"\0" * 1000}"))
    assert_equal "\e_Gi=1;OK\e\\", @replies
    @replies.clear
    kitty("a=T,f=24,s=1,v=1,i=1,o=z", Zlib.deflate("\0" * 1_000_000))
    assert_match(/i=1;EINVAL:too much compressed data/, @replies)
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
