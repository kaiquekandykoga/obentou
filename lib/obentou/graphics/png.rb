# frozen_string_literal: true

module Obentou
  module Graphics
    # Reads every kind of PNG, and writes 8-bit RGB and RGBA ones.
    class Png
      SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze
      CHANNELS = { 0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4 }.freeze
      # The bit depths that each color type can have.
      DEPTHS = { 0 => [1, 2, 4, 8, 16], 2 => [8, 16], 3 => [1, 2, 4, 8], 4 => [8, 16], 6 => [8, 16] }.freeze
      # Interlacing passes: first column and row, column and row steps.
      ADAM7 = [[0, 0, 8, 8], [4, 0, 8, 8], [0, 4, 4, 8], [2, 0, 4, 4], [0, 2, 2, 4], [1, 0, 2, 2], [0, 1, 1, 2]].freeze

      # Other programs ignore data after the last row. So does this one, but
      # it does not decompress without end.
      EXCESS_LIMIT = 64 * 1024

      class << self
        def decode(data) = new(data).decode

        def encode(width, height, pixels, channels: 4)
          stride = width * channels
          rows = Array.new(height) { |y| "\0".b << pixels.byteslice(y * stride, stride) }
          header = [width, height, 8, channels == 4 ? 6 : 2, 0, 0, 0].pack("NNC5")
          SIGNATURE + chunk("IHDR", header) + chunk("IDAT", Zlib.deflate(rows.join)) + chunk("IEND", "")
        end

        def chunk(type, data)
          body = type.b + data.b
          [data.bytesize].pack("N") + body + [Zlib.crc32(body)].pack("N")
        end
      end

      def initialize(data)
        @data = data.b
      end

      def decode
        raise DecodeError, "not a PNG file" unless @data.start_with?(SIGNATURE)

        read_chunks
        read_header
        bytes = inflate
        pixels = @interlaced ? decode_interlaced(bytes) : decode_pass(bytes, 0, @width, @height).first.join
        Image.new(width: @width, height: @height, channels: @output_channels, pixels:)
      end

      private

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

      def read_header
        @width, @height, @depth, @color, _, _, interlace = @chunks["IHDR"].unpack("NNC5")
        raise DecodeError, "damaged PNG header" unless interlace && DEPTHS[@color]&.include?(@depth)

        Graphics.check_size!(@width, @height)
        @interlaced = interlace == 1
        @bits = CHANNELS[@color] * @depth
        @transparency = @chunks["tRNS"] if @chunks.key?("tRNS")
        @output_channels = [4, 6].include?(@color) || @transparency ? 4 : 3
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
        when 3 then samples.map { |index| palette[index] || palette[0] }.join
        when 4 then samples.each_slice(2).flat_map { |gray, alpha| [gray, gray, gray, alpha] }.pack("C*")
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
        return samples.flat_map { |sample| [sample * scale] * 3 }.pack("C*") unless @transparency

        clear = transparent_samples(1).first
        samples.zip(whole_samples(samples, row)).flat_map do |sample, whole|
          gray = sample * scale
          [gray, gray, gray, whole == clear ? 0 : 255]
        end.pack("C*")
      end

      def expand_rgb(samples, row)
        return samples.pack("C*") unless @transparency

        clear = transparent_samples(3)
        samples.each_slice(3).zip(whole_samples(samples, row).each_slice(3)).flat_map do |rgb, whole|
          [*rgb, whole == clear ? 0 : 255]
        end.pack("C*")
      end

      # Only the high byte of a 16 bit sample is shown, but both are compared.
      def whole_samples(samples, row) = @depth == 16 ? row.pack("C*").unpack("n*") : samples

      def transparent_samples(count)
        raise DecodeError, "damaged PNG transparency" if @transparency.bytesize < count * 2

        @transparency.unpack("n#{count}")
      end

      def palette
        @palette ||= begin
          raise DecodeError, "damaged PNG palette" unless (@chunks["PLTE"].bytesize % 3).zero?

          alphas = @transparency&.bytes
          colors = @chunks["PLTE"].bytes.each_slice(3).with_index.map do |rgb, index|
            (alphas ? [*rgb, alphas[index] || 255] : rgb).pack("C*")
          end
          raise DecodeError, "PNG palette is missing" if colors.empty?

          colors
        end
      end
    end
  end
end
