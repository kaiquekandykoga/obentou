# frozen_string_literal: true

require "strscan"

module Obentou
  module Graphics
    # Reads DEC sixel graphics: bands of six pixels, drawn color by color.
    class Sixel
      COLOR_REGISTERS = 1024
      BAND = 6
      # Pixels are Ruby objects while drawing, so this is less than MAX_PIXELS.
      PIXEL_LIMIT = 16 * 1024 * 1024
      # The first colors of the VT340, in percent.
      DEFAULT_COLORS = [
        [0, 0, 0], [20, 20, 80], [80, 13, 13], [20, 80, 20], [80, 20, 80], [20, 80, 80], [80, 80, 20], [53, 53, 53],
        [26, 26, 26], [33, 33, 60], [60, 26, 26], [33, 60, 33], [60, 33, 60], [33, 60, 60], [60, 60, 33], [80, 80, 80]
      ].freeze
      # The color until the data selects one, as in xterm.
      DEFAULT_REGISTER = 3

      class << self
        # Returns nil when the data draws nothing.
        def decode(params, data) = new(params, data).decode

        # Packs channels between 0.0 and 1.0 as a big endian RGBA integer.
        def color(*channels)
          red, green, blue = channels.map { |value| (value.clamp(0, 1) * 255).round }
          (Color.rgb(red, green, blue) << 8) | 0xFF
        end
      end

      def initialize(params, data)
        # Files can have line breaks everywhere, even inside a number.
        @scanner = StringScanner.new(data.delete("\0- "))
        @transparent = Graphics.number(params.split(";")[1]) == 1
        @colors = DEFAULT_COLORS.map { |rgb| self.class.color(*rgb.map { |value| value / 100.0 }) }
        @color = @colors[DEFAULT_REGISTER]
        @rows = []
        @x = @band = @width = 0
      end

      def decode
        read_command until @scanner.eos?
        width = @width
        height = image_height
        width = [width, @raster_width].max if @raster_width
        return if width.zero? || height.zero?

        Graphics.check_size!(width, height)
        check_area!(width, height)
        Image.new(width:, height:, channels: 4, pixels: pixels(width, height))
      end

      private

      # The raster attributes do not limit the size, but they tell which rows of
      # the last band are only there because a band always has six.
      def image_height
        drawn = @rows.size
        return drawn unless @raster_height

        first_of_last_band = (drawn - 1) / BAND * BAND
        @raster_height > first_of_last_band ? @raster_height : drawn
      end

      def check_area!(width, height)
        raise DecodeError, "the sixel image is too large" if width * height > PIXEL_LIMIT
      end

      # Pixels that were not drawn have the color of register 0.
      def pixels(width, height)
        background = @transparent ? 0 : @colors[0]
        Array.new(height) do |y|
          row = @rows[y] || []
          row.concat([nil] * (width - row.size)) if row.size < width
          row.map { |color| color || background }.pack("N*")
        end.join
      end

      def read_command
        if (sixels = @scanner.scan(/[?-~]+/)) then sixels.each_byte { |byte| draw(byte - 63, 1) }
        elsif @scanner.skip(/!(\d+)([?-~])/) then draw(@scanner[2].ord - 63, [Graphics.number(@scanner[1]), 1].max)
        elsif @scanner.skip(/#(\d+)(?:;(\d+);(\d+);(\d+);(\d+))?/) then select_color
        elsif @scanner.skip(/\$/) then @x = 0
        elsif @scanner.skip(/-/) then next_band
        elsif @scanner.skip(/"(\d*);(\d*);(\d+);(\d+)/) then set_raster
        else @scanner.getch
        end
      end

      def next_band
        @x = 0
        @band += BAND
      end

      def set_raster
        @raster_width = [Graphics.number(@scanner[3]), MAX_SIDE].min
        @raster_height = [Graphics.number(@scanner[4]), MAX_SIDE].min
        @raster_width = @raster_height = nil if @raster_width.zero? || @raster_height.zero?
      end

      def select_color
        register = Graphics.number(@scanner[1]) % COLOR_REGISTERS
        values = [@scanner[3], @scanner[4], @scanner[5]].map { |digits| Graphics.number(digits) }
        case Graphics.number(@scanner[2])
        when 1 then @colors[register] = from_hls(*values)
        when 2 then @colors[register] = self.class.color(*values.map { |value| value / 100.0 })
        end
        @color = @colors[register] || @colors[0]
      end

      # In DEC's color wheel, blue is at 0 degrees and red at 120.
      def from_hls(hue, lightness, saturation)
        hue = ((hue + 240) % 360) / 60.0
        lightness /= 100.0
        chroma = (1 - ((2 * lightness) - 1).abs) * (saturation / 100.0)
        middle = chroma * (1 - ((hue % 2) - 1).abs)
        base = lightness - (chroma / 2)
        rgb = [[chroma, middle, 0], [middle, chroma, 0], [0, chroma, middle],
               [0, middle, chroma], [middle, 0, chroma], [chroma, 0, middle]][hue.to_i]
        self.class.color(*rgb.map { |value| value + base })
      end

      def draw(bits, count)
        count = [count, MAX_SIDE - @x].min
        return unless count.positive? && @band < MAX_SIDE - BAND

        right = @x + count
        width = [right, @width].max
        check_area!(width, [@band + bits.bit_length, @rows.size].max)
        y = @band
        while bits.positive?
          if bits.odd?
            row = (@rows[y] ||= [])
            count == 1 ? row[@x] = @color : row.fill(@color, @x, count)
          end
          bits >>= 1
          y += 1
        end
        @x = right
        @width = width
      end
    end
  end
end
