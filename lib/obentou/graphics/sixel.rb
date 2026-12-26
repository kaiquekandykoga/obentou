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
      # DEC: the sides of a pixel are at most 10 times as long as each other.
      LONGEST_SIDE = 10

      # Up to this many bytes of pixels for each byte of data are built at once.
      # That is fast, and the drawn rows of such an image could need more memory.
      EXPANSION = 512

      # The only frame of an image. A few bytes can declare millions of pixels,
      # and most images of a long output are never on the screen, so the pixels
      # are built when they are asked for. Until then, only the drawn rows exist.
      class Drawing
        attr_reader :bytesize

        # +rows+ are packed, and nil or shorter than +width+ where nothing was
        # drawn. Each is shown +repeat+ times.
        def initialize(rows:, width:, height:, repeat:, background:)
          @rows = rows
          @width = width
          @height = height
          @repeat = repeat
          @background = [background].pack("N")
          @bytesize = width * height * repeat * 4
        end

        def delay = 0

        def pixels
          @pixels ||= build.tap { @rows = nil }
        end

        private

        # Blank and repeated rows are only made once.
        def build
          blank = @background * (@width * @repeat)
          last_row = shown = nil
          Array.new(@height) do |y|
            row = @rows[y] or next blank
            next shown if row.equal?(last_row)

            last_row = row
            shown = row.ljust(@width * 4, @background) * @repeat
          end.join
        end
      end

      # The runs of one color in a row, in drawing order. A few bytes can repeat a
      # sixel thousands of times, so this takes less time than an array of pixels
      # until there are many of them.
      class Runs
        # Up to this many are kept in any row, and more in a wide one.
        COUNT = 32
        # At least this many pixels for each run.
        LENGTH = 8

        attr_reader :list

        def initialize
          @list = []
          @width = 0
        end

        def ==(other) = other.is_a?(Runs) && @list == other.list

        def add(x, count, color)
          @list.push(x, count, color)
          @width = x + count if x + count > @width
        end

        def many?
          size = @list.size / 3
          size > COUNT && size * LENGTH > @width
        end

        def to_pixels
          @list.each_slice(3).with_object([]) { |(x, count, color), row| row.fill(color, x, count) }
        end

        def pack(background, pixel_width)
          row = [background].pack("N") * (@width * pixel_width)
          @list.each_slice(3) do |x, count, color|
            length = count * pixel_width
            row.bytesplice(x * pixel_width * 4, length * 4, [color].pack("N") * length)
          end
          row
        end
      end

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
        @pixel_width = @pixel_height = 1
      end

      def decode
        read_command until @scanner.eos?
        width = @width
        height = image_height
        width = [width, @raster_width].max if @raster_width
        return if width.zero? || height.zero?

        shown_width = width * @pixel_width
        shown_height = height * @pixel_height
        Graphics.check_size!(shown_width, shown_height)
        check_area!(shown_width, shown_height)
        drawing = Drawing.new(rows: packed_rows(height), width: shown_width, height:, repeat: @pixel_height,
                              background:)
        drawing.pixels if drawing.bytesize <= @scanner.string.bytesize * EXPANSION
        Image.new(width: shown_width, height: shown_height, channels: 4, frames: [drawing])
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
      def background = @transparent ? 0 : @colors[0]

      # Equal rows next to each other are the same string.
      def packed_rows(height)
        last_row = packed = nil
        @rows.first(height).map do |row|
          next unless row
          next packed if row == last_row

          last_row = row
          packed = pack_row(row)
        end
      end

      def pack_row(row)
        return row.pack(background, @pixel_width) if row.is_a?(Runs)

        row = row.map { |color| color || background } unless row.all?
        row = row.flat_map { |color| [color] * @pixel_width } if @pixel_width > 1
        row.pack("N*")
      end

      def read_command
        if (sixels = @scanner.scan(/[?-~]+/)) then sixels.each_byte { |byte| draw(byte - 63, 1) }
        elsif @scanner.skip(/!(\d+)([?-~])/) then draw(@scanner[2].ord - 63, [Graphics.number(@scanner[1]), 1].max)
        elsif @scanner.skip(/#(\d*)(?:;(\d*))?(?:;(\d*))?(?:;(\d*))?(?:;(\d*))?/) then select_color
        elsif @scanner.skip(/\$/) then @x = 0
        elsif @scanner.skip(/-/) then next_band
        elsif @scanner.skip(/"(\d*)(?:;(\d*))?(?:;(\d*))?(?:;(\d*))?/) then set_raster
        else @scanner.getch
        end
      end

      def next_band
        @x = 0
        @band += BAND
      end

      def set_raster
        set_pixel_shape(*[@scanner[1], @scanner[2]].map { |digits| [Graphics.number(digits), 1].max })
        @raster_width = [Graphics.number(@scanner[3]), MAX_SIDE].min
        @raster_height = [Graphics.number(@scanner[4]), MAX_SIDE].min
        @raster_width = @raster_height = nil if @raster_width.zero? || @raster_height.zero?
      end

      # The shape is a proportion, and pixels are repeated to get it.
      def set_pixel_shape(height, width)
        divisor = height.gcd(width)
        @pixel_height, @pixel_width = [height, width].map { |side| (side / divisor).clamp(1, LONGEST_SIDE) }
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
            row = @rows[y]
            if !row.is_a?(Array) then add_run(y, count)
            elsif count > 1 then row.fill(@color, @x, count)
            else
              row[@x] = @color
            end
          end
          bits >>= 1
          y += 1
        end
        @x = right
        @width = width
      end

      def add_run(y, count)
        runs = (@rows[y] ||= Runs.new)
        runs.add(@x, count, @color)
        @rows[y] = runs.to_pixels if runs.many?
      end
    end
  end
end
