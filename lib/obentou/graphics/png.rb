# frozen_string_literal: true

module Obentou
  module Graphics
    # Reads every kind of PNG, and writes 8-bit RGB and RGBA ones.
    class Png
      SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze
      # The signature, and the length, type and data of the header.
      FIRST_CHUNK_END = 29
      CHANNELS = { 0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4 }.freeze
      # The bit depths that each color type can have.
      DEPTHS = { 0 => [1, 2, 4, 8, 16], 2 => [8, 16], 3 => [1, 2, 4, 8], 4 => [8, 16], 6 => [8, 16] }.freeze
      # Interlacing passes: first column and row, column and row steps.
      ADAM7 = [[0, 0, 8, 8], [4, 0, 8, 8], [0, 4, 4, 8], [2, 0, 4, 4], [0, 2, 2, 4], [1, 0, 2, 2], [0, 1, 1, 2]].freeze

      # Other programs ignore data after the last row. So does this one, but
      # it does not decompress without end.
      EXCESS_LIMIT = 64 * 1024

      # The most work for one picture, see #work. The terminal waits for it: Ruby
      # needs up to a second for a LARGE picture, and up to twelve for the limit.
      LARGE = 2 * 1024 * 1024
      WORK_LIMIT = 32 * 1024 * 1024
      BLACK = [0, 0, 0].freeze
      TRANSPARENT = "\0".b.freeze
      OPAQUE = "\xFF".b.freeze

      DEFLATE_TRIES = 20
      private_constant :DEFLATE_TRIES

      class << self
        def decode(data) = new(data).decode

        # Whether Ruby needs long for the picture. Reads only the header, and
        # raises DecodeError when nobody should decode the picture.
        def large?(data) = new(data).large?

        def encode(width, height, pixels, channels: 4)
          stride = width * channels
          rows = Array.new(height) { |y| "\0".b << pixels.byteslice(y * stride, stride) }
          header = [width, height, 8, channels == 4 ? 6 : 2, 0, 0, 0].pack("NNC5")
          SIGNATURE + chunk("IHDR", header) + chunk("IDAT", deflate(rows.join.b)) + chunk("IEND", "")
        end

        def chunk(type, data)
          body = type.b + data.b
          [data.bytesize].pack("N") + body + [Zlib.crc32(body)].pack("N")
        end

        private

        # In some versions of Ruby, such as 4.1.0, a signal that arrives meanwhile, such
        # as that of a child that ends, can make this fail, or return only a part of the
        # data without an error.
        def deflate(data)
          tries ||= 0
          packed = Zlib.deflate(data)
          Zlib.inflate(packed) == data ? packed : raise(Zlib::DataError, "damaged compressed data")
        rescue Zlib::Error
          (tries += 1) < DEFLATE_TRIES ? retry : raise
        end
      end

      def initialize(data)
        @data = data.b
      end

      def decode
        raise DecodeError, "not a PNG file" unless @data.start_with?(SIGNATURE)

        read_chunks
        read_header(@chunks["IHDR"])
        @transparency = @chunks["tRNS"] if @chunks.key?("tRNS")
        @output_channels = [4, 6].include?(@color) || @transparency ? 4 : 3
        bytes = inflate
        pixels = @interlaced ? decode_interlaced(bytes) : decode_pass(bytes, 0, @width, @height).first.join
        Image.new(width: @width, height: @height, channels: @output_channels, pixels:)
      end

      def large?
        type, header = @data.unpack("x12a4a13") if @data.bytesize >= FIRST_CHUNK_END
        return false unless type == "IHDR"

        read_header(header)
        work > LARGE
      end

      private

      # Filters take time for every byte, and colors for every pixel.
      def work = [expected_size, @width * @height].max

      def read_chunks
        @chunks = Hash.new { |chunks, type| chunks[type] = "".b }
        offset = SIGNATURE.bytesize
        while offset + 8 <= @data.bytesize
          length, type = @data.unpack("Na4", offset:)
          break if type == "IEND"

          @chunks[type] << @data.byteslice(offset + 8, length).to_s
          offset += length + 12
        end
      end

      def read_header(header)
        @width, @height, @depth, @color, compression, filter, interlace = header.unpack("NNC5")
        raise DecodeError, "damaged PNG header" unless interlace && DEPTHS[@color]&.include?(@depth)
        raise DecodeError, "unknown PNG method" unless compression.zero? && filter.zero? && interlace < 2

        Graphics.check_size!(@width, @height)
        @interlaced = interlace == 1
        @bits = CHANNELS[@color] * @depth
      end

      def stride(width) = ((width * @bits) + 7) / 8

      def passes
        ADAM7.map do |x, y, dx, dy|
          [x, y, dx, dy, (@width - x + dx - 1) / dx, (@height - y + dy - 1) / dy]
        end
      end

      def expected_size
        return (stride(@width) + 1) * @height unless @interlaced

        passes.sum { |*, width, height| width.positive? ? (stride(width) + 1) * height : 0 }
      end

      def inflate
        raise DecodeError, "the PNG picture is too large" if work > WORK_LIMIT

        expected = expected_size
        # A picture with all its pixels can still have a damaged checksum.
        output = Graphics.inflate(@chunks["IDAT"], limit: expected + EXCESS_LIMIT, strict: false)
        raise DecodeError, "PNG data is incomplete" if output.bytesize < expected

        output
      end

      # Returns the decoded rows and the offset after the last one.
      def decode_pass(bytes, offset, width, height)
        stride = stride(width)
        previous = [0] * stride
        rows = Array.new(height) do
          filter = bytes.getbyte(offset)
          row = bytes.byteslice(offset + 1, stride)
          offset += stride + 1
          previous = unfilter(filter, row.bytes, previous)
          expand(previous, width)
        end
        [rows, offset]
      end

      def decode_interlaced(bytes)
        output = "\0".b * (@width * @height * @output_channels)
        offset = 0
        passes.each do |x, y, dx, dy, width, height|
          next unless width.positive? && height.positive?

          rows, offset = decode_pass(bytes, offset, width, height)
          rows.each_with_index { |row, index| spread(output, row, x, y + (index * dy), dx) }
        end
        output
      end

      def spread(output, row, x, y, step)
        size = @output_channels
        (row.bytesize / size).times do |index|
          output.bytesplice(((y * @width) + x + (index * step)) * size, size, row, index * size, size)
        end
      end

      def unfilter(filter, row, previous)
        distance = [@bits / 8, 1].max
        case filter
        when 0 then row
        when 1 then unfilter_left(row, distance)
        when 2 then row.each_with_index.map { |byte, index| (byte + previous[index]) & 0xFF }
        when 3 then unfilter_average(row, previous, distance)
        when 4 then unfilter_paeth(row, previous, distance)
        else raise DecodeError, "unknown PNG filter: #{filter}"
        end
      end

      def unfilter_left(row, distance)
        index = distance
        size = row.size
        while index < size
          row[index] = (row[index] + row[index - distance]) & 0xFF
          index += 1
        end
        row
      end

      def unfilter_average(row, previous, distance)
        index = 0
        size = row.size
        while index < size
          left = index < distance ? 0 : row[index - distance]
          row[index] = (row[index] + ((left + previous[index]) >> 1)) & 0xFF
          index += 1
        end
        row
      end

      def unfilter_paeth(row, previous, distance)
        index = 0
        size = row.size
        while index < size
          up = previous[index]
          if index < distance
            row[index] = (row[index] + up) & 0xFF
          else
            left = row[index - distance]
            corner = previous[index - distance]
            to_left = (up - corner).abs
            to_up = (left - corner).abs
            to_corner = (left + up - corner - corner).abs
            nearest = to_up <= to_corner ? up : corner
            nearest = left if to_left <= to_up && to_left <= to_corner
            row[index] = (row[index] + nearest) & 0xFF
          end
          index += 1
        end
        row
      end

      # Turns a scanline of any format into 8-bit RGB or RGBA.
      def expand(row, width)
        samples = samples(row, width)
        case @color
        when 0 then expand_gray(samples, row)
        when 2 then expand_rgb(samples, row)
        when 3 then palette.values_at(*samples).join
        when 4 then expand_gray_with_alpha(samples)
        when 6 then samples.pack("C*")
        end
      end

      def samples(row, width)
        case @depth
        when 8 then row
        when 16 then row.each_slice(2).map(&:first)
        else unpack_small(row, width)
        end
      end

      def unpack_small(row, width)
        mask = (1 << @depth) - 1
        Array.new(width) do |x|
          bit = x * @depth
          (row[bit >> 3] >> (8 - @depth - (bit & 7))) & mask
        end
      end

      def expand_gray(samples, row)
        scale = @depth < 8 ? 255 / ((1 << @depth) - 1) : 1
        return grays(scale).values_at(*samples).join unless @transparency

        clear = transparent_samples(1).first
        return add_alpha(grays(scale).values_at(*samples), row.pack("C*").unpack("n*"), clear).join if @depth == 16

        @clear_grays ||= add_alpha(grays(scale), 0...256, clear)
        @clear_grays.values_at(*samples).join
      end

      # Makes one RGBA integer of the two bytes of each pixel.
      def expand_gray_with_alpha(samples)
        samples.pack("C*").unpack("n*").map { |pair| ((pair >> 8) * 0x01010100) | (pair & 0xFF) }.pack("N*")
      end

      def grays(scale) = @grays ||= Array.new(1 << [@depth, 8].min) { |sample| ([sample * scale] * 3).pack("C*") }

      def expand_rgb(samples, row)
        return samples.pack("C*") unless @transparency

        clear = transparent_samples(3)
        pixels = samples.pack("C*").scan(/.{3}/mn)
        # Only the high byte of a 16 bit sample is shown, but both are compared.
        return add_alpha(pixels, row.pack("C*").scan(/.{6}/mn), clear.pack("n3")).join if @depth == 16

        add_alpha(pixels, pixels, (clear.pack("C3") if clear.max < 256)).join
      end

      # A pixel is transparent when its whole value is +clear+.
      def add_alpha(pixels, values, clear)
        pixels.zip(values).map { |pixel, value| pixel + (value == clear ? TRANSPARENT : OPAQUE) }
      end

      def transparent_samples(count)
        raise DecodeError, "damaged PNG transparency" if @transparency.bytesize < count * 2

        @transparency.unpack("n#{count}")
      end

      # Every index has a color, also those that the file does not have.
      def palette
        @palette ||= begin
          raise DecodeError, "damaged PNG palette" unless (@chunks["PLTE"].bytesize % 3).zero?

          alphas = @transparency&.bytes
          colors = @chunks["PLTE"].bytes.each_slice(3).with_index.map do |rgb, index|
            (alphas ? [*rgb, alphas[index] || 255] : rgb).pack("C*")
          end
          raise DecodeError, "PNG palette is missing" if colors.empty?

          colors.fill((alphas ? [*BLACK, 255] : BLACK).pack("C*"), colors.size...256)
        end
      end
    end
  end
end
