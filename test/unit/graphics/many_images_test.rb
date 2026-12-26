# frozen_string_literal: true

require "test_helper"

class ManyImagesTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @terminal = build_terminal(cols: 80, rows: 24)
    @terminal.set_cell_size(10, 20)
  end

  def placements = @terminal.screen.placements

  # Shows small images on a thousand lines, and most of them are in the history.
  def show_thousand_images
    pixel = ["\xFF\x00\x00\xFF".b].pack("m0")
    @terminal.feed((1..1000).map { |id| "\e_Ga=T,f=32,s=1,v=1,i=#{id},q=2,C=1,c=3,r=3;#{pixel}\e\\\n" }.join)
    assert_equal 1000, placements.size
  end

  # Another program can disturb one of the runs.
  def time_of
    Array.new(3) do
      GC.start
      started = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      yield
      Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - started
    end.min
  end

  # Computers differ in speed, so the time is compared with that of one comparison
  # for each image and sequence.
  def time_of_comparisons(count)
    last_row = @terminal.screen.base + @terminal.screen.rows
    time_of { count.times { placements.count { |placement| placement.row > last_row } } }
  end

  data("adding" => ["\ePq~\e\\", 1001, 6.5], "deleting nothing" => ["\e_Ga=d,d=c\e\\", 1000, 4.5])
  test "many images in the history do not make it slow" do |(sequence, count, limit)|
    show_thousand_images
    @terminal.feed("\e[1;80H")
    repeats = 16_384 / sequence.bytesize
    time = time_of { @terminal.feed(sequence * repeats) }
    assert_operator time / time_of_comparisons(repeats), :<, limit
    assert_equal count, placements.size
  end

  test "an image that is shown in turns with others counts once for the size limit" do
    size = 16 * 1024 * 1024
    images = Array.new(3) { Obentou::Graphics::Image.new(width: 1, height: 1, channels: 1, pixels: "a") }
    images.each_with_index { |image, index| image.define_singleton_method(:bytesize) { size * (index + 8) } }
    12.times do |index|
      @terminal.feed("\e[2;#{index + 1}H")
      @terminal.place_image(images[index % 3], move: :stay)
    end
    assert_equal 12, placements.size
    huge = Obentou::Graphics::Image.new(width: 1, height: 1, channels: 1, pixels: "a")
    huge.define_singleton_method(:bytesize) { size * 15 }
    @terminal.feed("\e[H")
    @terminal.place_image(huge, move: :stay)
    assert_equal 2, placements.size
    assert_same images[2], placements.first.image
    assert_same huge, placements.last.image
  end
end
