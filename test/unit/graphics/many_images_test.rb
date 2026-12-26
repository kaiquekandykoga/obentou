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

  data("adding" => ["\ePq~\e\\", 1001, 0.9], "deleting nothing" => ["\e_Ga=d,d=c\e\\", 1000, 0.4])
  test "many images in the history do not make it slow" do |(sequence, count, limit)|
    show_thousand_images
    @terminal.feed("\e[1;80H")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @terminal.feed(sequence * (16_384 / sequence.bytesize))
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, limit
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
