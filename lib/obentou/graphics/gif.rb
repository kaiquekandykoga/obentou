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
      # Applications whose extension says how often an animation repeats.
      LOOPING = %w[NETSCAPE2.0 ANIMEXTS1.0].freeze
      # Interlacing passes: first row and step.
      INTERLACE = [[0, 8], [4, 8], [2, 4], [1, 2]].freeze

      Control = Data.define(:disposal, :delay, :transparent)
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
        # Some encoders write no size. Like in browsers, the first frame has it.
        @sized = @width.positive? && @height.positive?
        Graphics.check_size!(@width, @height) if @sized
        @colors = read_colors(flags)
        @canvas = Array.new(@width * @height, 0)
        @frames = []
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

      # Colors are kept as big endian RGBA integers.
      def read_colors(flags)
        return unless flags.anybits?(0x80)

        count = 2 << (flags & 7)
        read("C*", count * 3).each_slice(3).map { |red, green, blue| (Color.rgb(red, green, blue) << 8) | 0xFF }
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

      # Returns nil at the end of the list.
      def read_sub_block
        size = read("C", 1).first
        read("a*", size).first if size.positive?
      end

      def read_frame
        _, x, y, width, height, flags = read("CvvvvC", 10)
        colors = read_colors(flags) || @colors or raise DecodeError, "the GIF has no colors"
        Graphics.check_size!(width, height)
        x, y = take_size(width, height) unless @sized
        code_size = read("C", 1).first
        indexes = decompress(read_sub_blocks, code_size, width * height)
        check_total_size!

        before = @canvas.dup if @control.disposal == 3
        draw(indexes, colors, x, y, width, row_order(height, flags.anybits?(0x40)))
        @frames << Frame.new(pixels: @canvas.pack("N*"), delay: @control.delay)
        dispose(before, x, y, width, height)
        @control = NO_CONTROL
        true
      end

      # The first frame fills the picture, wherever it says that it is.
      def take_size(width, height)
        @width = width
        @height = height
        @canvas = Array.new(width * height, 0)
        @sized = true
        [0, 0]
      end

      def check_total_size!
        return if (@frames.size + 1) * @width * @height <= MAX_PIXELS

        raise DecodeError, "the GIF animation is too large"
      end

      def row_order(height, interlaced)
        return (0...height).to_a unless interlaced

        INTERLACE.flat_map { |first, step| (first...height).step(step).to_a }
      end

      def draw(indexes, colors, x, y, width, rows)
        transparent = @control.transparent
        visible = [width, @width - x].min
        rows.each_with_index do |row, source|
          target = y + row
          next if target >= @height

          visible.times do |column|
            index = indexes[(source * width) + column]
            next if index.nil? || index == transparent

            @canvas[(target * @width) + x + column] = colors[index] || 0xFF
          end
        end
      end

      def dispose(before, x, y, width, height)
        case @control.disposal
        when 2
          visible = [width, @width - x].min
          return unless visible.positive?

          y.upto([y + height, @height].min - 1) { |row| @canvas.fill(0, (row * @width) + x, visible) }
        when 3 then @canvas = before
        end
      end

      def decompress(data, code_size, limit)
        raise DecodeError, "damaged GIF data" unless code_size.between?(1, 11)

        clear = 1 << code_size
        output = []
        table = nil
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
              table = Array.new(clear) { |index| [index] }.push(nil, nil)
              width = code_size + 1
              previous = nil
              next
            end
            return output if code == clear + 1 || output.size >= limit

            table ||= Array.new(clear) { |index| [index] }.push(nil, nil)
            entry = table[code] || (previous && (previous + [previous[0]])) or return output
            output.concat(entry)
            if previous && table.size < MAX_CODE
              table << (previous + [entry[0]])
              width += 1 if table.size == (1 << width) && width < 12
            end
            previous = entry
          end
        end
        output
      end
    end
  end
end
