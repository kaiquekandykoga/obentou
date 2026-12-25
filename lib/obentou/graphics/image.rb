# frozen_string_literal: true

module Obentou
  module Graphics
    # +delay+ is how long the frame stays on the screen, in milliseconds.
    Frame = Data.define(:pixels, :delay) do
      def bytesize = pixels.bytesize
    end

    # Decoded pixels, with 3 (RGB) or 4 (RGBA) bytes each and no padding.
    class Image
      attr_reader :width, :height, :channels, :frames, :plays
      attr_accessor :id, :number

      # +plays+ is how often an animation runs; nil means forever.
      def initialize(width:, height:, channels:, pixels: nil, frames: nil, plays: nil)
        @width = width
        @height = height
        @channels = channels
        @plays = plays
        @frames = frames || [Frame.new(pixels:, delay: 0)]
        @duration = 0
        # When each frame ends. An animation can have thousands of frames.
        @ends = @frames.map { |frame| @duration += frame.delay }
      end

      def pixels = @frames.first.pixels
      def animated? = @frames.size > 1 && @duration.positive?
      def bytesize = @bytesize ||= @frames.sum(&:bytesize)

      # The frame to show +time+ milliseconds after the animation started.
      def frame_index(time) = locate(time).first

      # Returns nil when the animation is over.
      def time_to_next_frame(time) = locate(time).last

      private

      def locate(time)
        return [0, 0] unless animated?
        return [@frames.size - 1, nil] if @plays && time >= @plays * @duration

        moment = time % @duration
        index = @ends.bsearch_index { |finish| finish > moment }
        [index, @ends[index] - moment]
      end
    end
  end
end
