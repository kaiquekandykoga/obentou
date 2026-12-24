# frozen_string_literal: true

module Obentou
  module Graphics
    # Turns and mirrors an image with one frame for a value of Orientation. Each
    # value is made of up to three steps: exchange the rows and the columns,
    # reverse the order of the rows, and reverse the pixels in each row.
    #
    # The terminal waits for it, so it handles a pixel as one integer.
    class Turning
      EXCHANGED = [5, 6, 7, 8].freeze
      ROWS_REVERSED = [3, 4, 7, 8].freeze
      PIXELS_REVERSED = [2, 3, 6, 7].freeze

      # This many columns become rows at once. More are not faster, but every
      # pixel among them needs 8 bytes.
      STRIP = 128

      def self.apply(image, value) = value == Orientation::NORMAL ? image : new(image, value).apply

      def initialize(image, value)
        @image = image
        @channels = image.channels
        @exchanged = EXCHANGED.include?(value)
        @rows_reversed = ROWS_REVERSED.include?(value)
        @pixels_reversed = PIXELS_REVERSED.include?(value)
      end

      def apply
        width = @image.width
        height = @image.height
        rows = @exchanged ? columns : Array.new(height) { |y| row(y) }
        rows.reverse! if @rows_reversed
        width, height = height, width if @exchanged
        Image.new(width:, height:, channels: @channels, pixels: rows.join)
      end

      private

      def row(y)
        return slice(0, y, @image.width) unless @pixels_reversed

        pack(unpack(0, y, @image.width).reverse!)
      end

      def columns
        0.step(@image.width - 1, STRIP).flat_map do |x|
          width = [STRIP, @image.width - x].min
          strip = Array.new(@image.height) { |y| unpack(x, y, width) }
          strip.transpose.map { |column| pack(@pixels_reversed ? column.reverse! : column) }
        end
      end

      def slice(x, y, width)
        @image.pixels.byteslice(((y * @image.width) + x) * @channels, width * @channels)
      end

      def unpack(x, y, width)
        pixels = slice(x, y, width)
        pixels << 0 if @channels == 3
        pixels.unpack(format(width))
      end

      def pack(pixels) = pixels.pack(format(pixels.size))

      # Without alpha, each integer also has the first byte of the next pixel,
      # and "X" goes back over it.
      def format(count) = @channels == 4 ? "L*" : "LX" * count
    end
  end
end
