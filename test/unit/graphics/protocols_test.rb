# frozen_string_literal: true

require "test_helper"
require "tempfile"
require "tmpdir"

class GraphicsProtocolsTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @terminal = build_terminal(cols: 20, rows: 10)
    @terminal.set_cell_size(10, 20)
  end

  def kitty(control, payload = "")
    @terminal.feed("\e_G#{control};#{[payload].pack("m0")}\e\\")
  end

  def placements = @terminal.screen.placements

  test "kitty: transmits and shows raw pixels" do
    kitty("a=T,f=24,s=25,v=30,i=7", "\xFF\x00\x00".b * 750)
    placement = placements.first
    assert_equal [3, 2], [placement.cols, placement.rows]
    assert_equal [25, 30, 3], [placement.image.width, placement.image.height, placement.image.channels]
    assert_equal "\e_Gi=7;OK\e\\", @replies
    assert_equal [3, 1], cursor(@terminal)
  end

  test "kitty: joins chunks and inflates" do
    data = [Zlib.deflate("\1\2\3\4" * 4)].pack("m0")
    @terminal.feed("\e_Ga=T,f=32,s=2,v=2,o=z,m=1,q=2;#{data[0, 8]}\e\\")
    @terminal.feed("\e_Gm=0;#{data[8..]}\e\\")
    assert_equal "\1\2\3\4" * 4, placements.first.image.pixels
    assert_empty @replies
  end

  test "kitty: shows an image that was transmitted before" do
    kitty("a=t,f=100,i=3", Obentou::Graphics::Png.encode(10, 20, "\0" * 800))
    assert_empty placements
    kitty("a=p,i=3,c=4,r=2,C=1,z=-1")
    assert_equal [4, 2, -1], [placements[0].cols, placements[0].rows, placements[0].z]
    assert_equal [0, 0], cursor(@terminal)
  end

  test "kitty: replaces the placement with the same id" do
    kitty("a=T,f=24,s=1,v=1,i=1,p=5,C=1", "abc")
    kitty("a=p,i=1,p=5,c=9,C=1")
    assert_equal [9], placements.map(&:cols)
  end

  test "kitty: deletes placements" do
    kitty("a=T,f=24,s=1,v=1,i=1", "abc")
    kitty("a=T,f=24,s=1,v=1,i=2", "abc")
    kitty("a=d,d=i,i=1")
    assert_equal([2], placements.map { |placement| placement.image.id })
    kitty("a=d")
    assert_empty placements
  end

  test "kitty: deletes the data of an image by its number even when it is not shown" do
    kitty("a=t,f=24,s=1,v=1,I=7", "abc")
    kitty("a=d,d=N,I=7")
    @replies.clear
    kitty("a=p,I=7")
    assert_match(/I=7;ENOENT/, @replies)
  end

  test "kitty: keeps the data that another placement of the number uses" do
    kitty("a=T,f=24,s=1,v=1,I=7,p=1", "abc")
    kitty("a=p,I=7,p=2")
    kitty("a=d,d=N,I=7,p=1")
    assert_equal [2], placements.map(&:id)
    @replies.clear
    kitty("a=p,I=7,p=3")
    assert_match(/I=7,p=3;OK/, @replies)
  end

  data("id" => "i", "id and data" => "I", "number" => "n", "number and data" => "N")
  test "kitty: deletes nothing when the id or number is missing" do |target|
    @terminal.feed("\ePq~\e\\ab")
    kitty("a=T,f=24,s=1,v=1", "abc")
    kitty("a=T,f=24,s=1,v=1,i=1", "abc")
    kitty("a=d,d=#{target}")
    assert_equal 3, placements.size
  end

  test "keeps a limited number of placements and removes the oldest" do
    limit = Obentou::Terminal::GraphicsProtocols::PLACEMENT_COUNT_LIMIT
    assert_equal 1024, limit
    kitty("a=t,f=24,s=1,v=1,i=1,q=2", "abc")
    (1..(limit + 2)).each { |id| kitty("a=p,i=1,p=#{id},C=1,q=2") }
    assert_equal (3..(limit + 2)).to_a, placements.map(&:id)
  end

  test "kitty: answers a query without storing anything" do
    kitty("a=q,i=31,s=1,v=1,f=24", "abc")
    assert_equal "\e_Gi=31;OK\e\\", @replies
    kitty("a=p,i=31")
    assert_match(/i=31;ENOENT/, @replies)
  end

  test "kitty: reports bad data" do
    kitty("a=T,f=24,s=9,v=9,i=4", "abc")
    assert_match(/\A\e_Gi=4;EINVAL/, @replies)
    kitty("a=T,f=100,i=5", "junk")
    assert_match(/i=5;EINVAL/, @replies)
  end

  test "kitty: reads a file and removes only temporary ones made for it" do
    Dir.mktmpdir do |directory|
      plain = File.join(directory, "plain.rgb")
      temporary = File.join(directory, "tty-graphics-protocol-1.rgb")
      [plain, temporary].each { |path| File.binwrite(path, "abc") }
      kitty("a=T,f=24,s=1,v=1,t=t", plain)
      kitty("a=T,f=24,s=1,v=1,t=t", temporary)
      assert_equal 2, placements.size
      assert_true File.exist?(plain)
      assert_false File.exist?(temporary)
    end
  end

  test "kitty: refuses devices and missing files" do
    kitty("a=T,f=24,s=1,v=1,t=f,i=1", "/dev/zero")
    kitty("a=T,f=24,s=1,v=1,t=f,i=1", "/nonexistent")
    assert_equal 2, @replies.scan("EBADF").size
    assert_empty placements
  end

  test "kitty: refuses a file offset that no file can have" do
    Tempfile.create("image") do |file|
      %w[99999999999999999999999 -99999999999999999999999 -1].each do |offset|
        kitty("a=t,i=1,t=f,s=1,v=1,O=#{offset}", file.path)
      end
    end
    assert_equal 3, @replies.scan("\e_Gi=1;EBADF").size
  end

  test "sixel: places the image and leaves the cursor on its last row" do
    @terminal.feed("ab\ePq#1;2;100;0;0!15~-!15~-!15~-!15~\e\\")
    assert_equal([2, 2, 2, 0], placements[0].then { |place| [place.col, place.cols, place.rows, place.row] })
    assert_equal [2, 1], cursor(@terminal)
  end

  test "iterm: shows an inline image at the requested size" do
    data = [Obentou::Graphics::Png.encode(40, 20, "\0" * 3200)].pack("m0")
    @terminal.feed("\e]1337;File=inline=1;width=8:#{data}\a")
    assert_equal [8, 2], [placements[0].cols, placements[0].rows]
    @terminal.feed("\e]1337;File=inline=1;width=50%;height=3;preserveAspectRatio=0:#{data}\a")
    assert_equal [10, 3], [placements[1].cols, placements[1].rows]
  end

  def png(width, height) = Obentou::Graphics::Png.encode(width, height, "\0" * (width * height * 4))

  def iterm(options, image)
    @terminal.feed("\e]1337;File=inline=1;#{options}:#{[image].pack("m0")}\a")
  end

  def cells(placement) = [placement.cols, placement.rows]

  # Proportions in pixels, with cells of 10x20.
  def proportions(placement) = (placement.width * 10).fdiv(placement.height * 20)

  test "kitty: limits the side that follows from the proportions" do
    kitty("a=T,f=100,c=1000", png(1, 2000))
    kitty("a=T,f=100,r=1000", png(2000, 1))
    assert_equal([[1, 1000], [1000, 1]], placements.map { |placement| cells(placement) })
    assert_in_delta 1 / 2000.0, proportions(placements[0]), 1e-9
    assert_in_delta 2000, proportions(placements[1]), 1e-6
  end

  data("cells" => 1000, "pixels" => "10000px", "percent" => "100%")
  test "iterm: limits the height that follows from the proportions" do |width|
    iterm("width=#{width}", png(1, 2000))
    assert_equal [1, 1000], cells(placements[0])
    assert_in_delta 1 / 2000.0, proportions(placements[0]), 1e-9
  end

  data("cells" => 1000, "pixels" => "16384px", "percent" => "100%")
  test "iterm: limits the width that follows from the proportions" do |height|
    iterm("height=#{height}", png(2000, 1))
    assert_equal [1000, 1], cells(placements[0])
    assert_in_delta 2000, proportions(placements[0]), 1e-6
  end

  test "iterm: keeps two given sizes that ignore the proportions" do
    iterm("width=1000;height=2;preserveAspectRatio=0", png(1, 2000))
    assert_equal [1000, 2], cells(placements[0])
  end

  test "iterm: shows at least one pixel" do
    @terminal.set_cell_size(1, 1)
    iterm("width=1%;height=1%;preserveAspectRatio=0", png(4, 4))
    assert_equal [1, 1], cells(placements[0])
  end

  test "iterm: ignores downloads and unknown data" do
    @terminal.feed("\e]1337;File=inline=0:AAAA\a\e]1337;File=inline=1:AAAA\a")
    assert_empty placements
  end

  test "an image taller than the screen scrolls" do
    kitty("a=T,f=24,s=10,v=300,i=1", "abc" * 3000)
    assert_equal 15, placements[0].rows
    assert_equal 9, cursor(@terminal)[1]
    assert_equal(-5, placements[0].row - @terminal.screen.base)
  end

  test "the store forgets the oldest unused images when it is full" do
    store = Obentou::Graphics::Store.new(limit: 10)
    first = Obentou::Graphics::Image.new(width: 2, height: 1, channels: 3, pixels: "123456")
    second = Obentou::Graphics::Image.new(width: 2, height: 1, channels: 3, pixels: "123456")
    store.add(first, id: 1)
    store.add(second, id: 2)
    assert_nil store[1]
    assert_same second, store[2]
  end
end

class StoreTest < Test::Unit::TestCase
  Store = Obentou::Graphics::Store

  def image(size = 3)
    Obentou::Graphics::Image.new(width: 1, height: 1, channels: 3, pixels: "a" * size)
  end

  def numbers(store) = store.instance_variable_get(:@numbers)

  test "keeps a limited number of images and removes the oldest" do
    assert_equal 4096, Store::COUNT_LIMIT
    store = Store.new
    (1..(Store::COUNT_LIMIT + 2)).each { |id| store.add(image, id:, number: id) }
    assert_equal [nil, nil], [store[1], store[2]]
    assert_equal 3, store[3].id
    assert_equal Store::COUNT_LIMIT, numbers(store).size
  end

  test "forgets the number of an image that is gone" do
    store = Store.new(limit: 6)
    store.add(image, id: 1, number: 7)
    store.add(image(6), id: 2)
    store.delete(2)
    store.add(image, id: 1)
    assert_nil store.find_by_number(7)
    assert_empty numbers(store)
  end

  test "a number stays with the newest image that has it" do
    store = Store.new
    store.add(image, id: 1, number: 7)
    newest = store.add(image, id: 2, number: 7)
    store.delete(1)
    assert_same newest, store.find_by_number(7)
  end

  test "counts the bytes of the images that are still there" do
    store = Store.new(limit: 10)
    5.times { store.add(image(6), id: 1) }
    store.add(image(4), id: 2)
    assert_equal [1, 2], [store[1].id, store[2].id]
    2.times { store.delete(1) }
    store.add(image(6), id: 3)
    assert_equal [2, 3], [store[2].id, store[3].id]
    store.clear
    store.add(image(6), id: 4)
    store.add(image(4), id: 5)
    assert_equal [4, 5], [store[4].id, store[5].id]
    store.add(image(1), id: 6)
    assert_equal [nil, 5, 6], [store[4], store[5].id, store[6].id]
  end

  test "sums the bytes only once per image" do
    sums = 0
    images = Array.new(50) do
      image.tap { |one| one.define_singleton_method(:bytesize) { super().tap { sums += 1 } } }
    end
    store = Store.new
    images.each_with_index { |one, index| store.add(one, id: index + 1) }
    assert_operator sums, :<=, 100
  end
end

class ImageTest < Test::Unit::TestCase
  test "picks the animation frame for a moment" do
    frames = [["a", 100], ["b", 50]].map { |pixels, delay| Obentou::Graphics::Frame.new(pixels:, delay:) }
    image = Obentou::Graphics::Image.new(width: 1, height: 1, channels: 1, frames:)
    assert_equal([0, 0, 1, 0], [0, 99, 100, 150].map { |time| image.frame_index(time) })
    assert_equal 1, image.time_to_next_frame(99)
    assert_equal 50, image.time_to_next_frame(100)
  end

  test "stays on the last frame after the last play" do
    frames = [["a", 100], ["b", 50]].map { |pixels, delay| Obentou::Graphics::Frame.new(pixels:, delay:) }
    image = Obentou::Graphics::Image.new(width: 1, height: 1, channels: 1, frames:, plays: 2)
    times = [0, 149, 150, 299, 300, 10_000]
    assert_equal([0, 1, 0, 1, 1, 1], times.map { |time| image.frame_index(time) })
    assert_equal([100, 1, 100, 1, nil, nil], times.map { |time| image.time_to_next_frame(time) })
  end
end
