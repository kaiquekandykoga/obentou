# frozen_string_literal: true

module Obentou
  module Graphics
    # Reads still and animated GIF files. Frames are composed, so each one is
    # a complete RGBA picture.
    class Gif
      # Delays below this are treated by browsers as "unspecified".
      SHORTEST_DELAY = 20
      DEFAULT_DELAY = 100
      MAX_CODE = 4096
      # Every frame costs time, even one of a single pixel. This many last for minutes.
      FRAME_LIMIT = 10_000
      # Applications whose extension says how often an animation repeats.
      LOOPING = %w[NETSCAPE2.0 ANIMEXTS1.0].freeze
      # Interlacing passes: first row and step.
      INTERLACE = [[0, 8], [4, 8], [2, 4], [1, 2]].freeze

      Control = Data.define(:disposal, :delay, :transparent)
      # Some encoders write 4 to restore what was under the frame.
      RESTORE = [3, 4].freeze
      BLACK = 0xFF
      CLEAR = "\0\0\0\0".b.freeze
      NO_CONTROL = Control.new(disposal: 0, delay: DEFAULT_DELAY, transparent: nil)

      def self.decode(data) = new(data).decode

      def initialize(data)
        @data = data.b
        @offset = 0
      end

      def decode
        raise DecodeError, "not a GIF file" unless @data.start_with?("GIF87a", "GIF89a")

        @offset = 6
        @width, @height, flags = read("vvCCC", 7)
        @colors = read_colors(flags)
        @frames = []
        @area = 0
        @control = NO_CONTROL
        @plays = 1
        nil while read_block
        raise DecodeError, "the GIF has no image" if @frames.empty?

        Image.new(width: @width, height: @height, channels: 4, frames: @frames, plays: @plays)
      end

      private

      def read(format, size)
        values = @data.byteslice(@offset, size)
        raise DecodeError, "the GIF is incomplete" if values.nil? || values.bytesize < size

        @offset += size
        values.unpack(format)
      end

      # Colors are kept as big endian RGBA integers. All 256 have one.
      def read_colors(flags)
        return unless flags.anybits?(0x80)

        count = 2 << (flags & 7)
        read("C*", count * 3).each_slice(3).map { |red, green, blue| (Color.rgb(red, green, blue) << 8) | 0xFF }
                             .fill(BLACK, count...256)
      end

      # A damaged file still shows the frames before the damage. Some encoders
      # write stray zero bytes between two blocks.
      def read_block
        @offset = @data.index(/[^\0]/n, @offset) || @data.bytesize
        case @data.getbyte(@offset)
        when 0x21 then read_extension
        when 0x2C then read_frame
        else false
        end
      rescue DecodeError
        raise if @frames.empty?

        false
      end

      def read_extension
        _, label = read("CC", 2)
        return read_application if label == 0xFF

        data = read_sub_blocks
        # A control is only for the next picture, and text is one too.
        @control = NO_CONTROL if label == 0x01
        if label == 0xF9 && data.bytesize >= 4
          flags, delay, transparent = data.unpack("CvC")
          delay *= 10
          @control = Control.new(disposal: (flags >> 2) & 7, delay: delay < SHORTEST_DELAY ? DEFAULT_DELAY : delay,
                                 transparent: flags.anybits?(1) ? transparent : nil)
        end
        true
      end

      def read_application
        name = read_sub_block or return true
        looping = LOOPING.include?(name)
        while (block = read_sub_block)
          id, repeats = block.unpack("Cv")
          @plays = repeats.zero? ? nil : repeats + 1 if looping && id == 1 && repeats
        end
        true
      end

      def read_sub_blocks
        data = "".b
        while (block = read_sub_block)
          data << block
        end
        data
      end

      # When the file ends too early, there is nothing to show but this part.
      def read_picture_data
        start = @offset
        read_sub_blocks
      rescue DecodeError
        raise if @frames.any?

        @offset = start
        data = "".b
        while (size = @data.getbyte(@offset))
          data << @data.byteslice(@offset + 1, size)
          @offset += size + 1
        end
        data.empty? ? raise : data
      end

      # Returns nil at the end of the list.
      def read_sub_block
        size = read("C", 1).first
        read("a*", size).first if size.positive?
      end

      def read_frame
        _, x, y, width, height, flags = read("CvvvvC", 10)
        colors = read_colors(flags) || @colors or raise DecodeError, "the GIF has no colors"
        Graphics.check_size!(width, height)
        raise DecodeError, "the GIF animation is too long" if @frames.size >= FRAME_LIMIT

        x, y = prepare_canvas(x, y, width, height) if @frames.empty?
        count_pixels(width, height)
        code_size = read("C", 1).first
        raise DecodeError, "damaged GIF data" unless code_size.between?(1, 8)

        indexes = decompress(read_picture_data, code_size, width * height)

        before = @canvas.dup if RESTORE.include?(@control.disposal)
        draw(indexes, colors, x, y, width, row_order(height, flags.anybits?(0x40)))
        @frames << Frame.new(pixels: @canvas.join, delay: @control.delay)
        dispose(before, x, y, width, height)
        @control = NO_CONTROL
        true
      end

      # Some encoders write no size, or a wrong one. As in browsers, a first
      # frame that does not fit fills the picture, wherever it says that it is.
      def prepare_canvas(x, y, width, height)
        fits = width <= @width && height <= @height
        unless fits
          x = y = 0
          @width = width
          @height = height
        end
        Graphics.check_size!(@width, @height)
        # Rows of RGBA bytes, which are replaced and never changed.
        @canvas = Array.new(@height, CLEAR * @width)
        [x, y]
      end

      # A frame costs time for all its pixels, also for those outside of the
      # picture, and memory for the whole picture.
      def count_pixels(width, height)
        @area += [@width * @height, width * height].max
        raise DecodeError, "the GIF animation is too large" if @area > MAX_PIXELS
      end

      def row_order(height, interlaced)
        return (0...height).to_a unless interlaced

        INTERLACE.flat_map { |first, step| (first...height).step(step).to_a }
      end

      def draw(indexes, colors, x, y, width, rows)
        visible = [width, @width - x].min
        return unless visible.positive?

        colors = colors.dup.tap { |copy| copy[@control.transparent] = nil } if @control.transparent
        rows.each_with_index do |row, source|
          next if y + row >= @height

          part = indexes.byteslice(source * width, visible) or break
          paint(y + row, x, part, colors)
        end
      end

      def paint(y, x, indexes, colors)
        pixels = colors.values_at(*indexes.bytes)
        if @control.transparent
          below = @canvas[y].unpack("N#{pixels.size}", offset: x * 4)
          pixels = pixels.zip(below).map { |color, old| color || old }
        end
        replace(y, x, pixels.pack("N*"))
      end

      def replace(y, x, pixels)
        row = @canvas[y].dup
        row[x * 4, pixels.bytesize] = pixels
        @canvas[y] = row
      end

      def dispose(before, x, y, width, height)
        case @control.disposal
        when 2
          visible = [width, @width - x].min
          return unless visible.positive?

          y.upto([y + height, @height].min - 1) { |row| replace(row, x, CLEAR * visible) }
        when *RESTORE then @canvas = before
        end
      end

      # Every code stands for a string of color indexes. The first ones are one
      # color each, and the two after them are the clear code and the end.
      def decompress(data, code_size, limit)
        parts = []
        clear = 1 << code_size
        first_codes = Array.new(clear) { |index| [index].pack("C") }.push(nil, nil).freeze
        table = first_codes.dup
        previous = nil
        width = code_size + 1
        buffer = bits = 0
        data.each_byte do |byte|
          buffer |= byte << bits
          bits += 8
          while bits >= width
            code = buffer & ((1 << width) - 1)
            buffer >>= width
            bits -= width
            if code == clear
              table = first_codes.dup
              width = code_size + 1
              previous = nil
              next
            end
            return parts.join if code == clear + 1 || limit <= 0

            # Only the code that comes next can be used before it is in the table.
            entry = table[code] || (previous && code == table.size && (previous + previous[0])) or return parts.join
            parts << entry
            limit -= entry.bytesize
            if previous && table.size < MAX_CODE
              table << (previous + entry[0])
              width += 1 if table.size == (1 << width) && width < 12
            end
            previous = entry
          end
        end
        parts.join
      end
    end
  end
end
