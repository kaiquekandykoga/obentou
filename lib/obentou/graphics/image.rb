# frozen_string_literal: true

module Obentou
  module Graphics
    # +delay+ is how long the frame stays on the screen, in milliseconds.
    Frame = Data.define(:pixels, :delay)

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
        @duration = @frames.sum(&:delay)
      end

      def pixels = @frames.first.pixels
      def animated? = @frames.size > 1 && @duration.positive?
      def bytesize = @bytesize ||= @frames.sum { |frame| frame.pixels.bytesize }

      # The frame to show +time+ milliseconds after the animation started.
      def frame_index(time) = locate(time).first

      # Returns nil when the animation is over.
      def time_to_next_frame(time) = locate(time).last

      private

      def locate(time)
        return [0, 0] unless animated?
        return [@frames.size - 1, nil] if @plays && time >= @plays * @duration

        rest = time % @duration
        @frames.each_with_index do |frame, index|
          return [index, frame.delay - rest] if rest < frame.delay

          rest -= frame.delay
        end
      end
    end
  end
end
