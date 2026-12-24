# frozen_string_literal: true

module Obentou
  module Graphics
    # Cameras store a JPEG as the sensor saw it, and tell in the EXIF data how
    # to turn it. Reads that value, from 1 (as it is) to 8, see Turning.
    class Orientation
      NORMAL = 1
      VALUES = (1..8)
      TAG = 0x0112
      SHORT = 3
      EXIF = "Exif\0\0"
      APP1 = 0xE1
      # The picture data starts, or the file ends: no EXIF data comes after it.
      LAST_MARKERS = [0xDA, 0xD9].freeze
      # The letters of String#unpack for 16 and 32 bits.
      BYTE_ORDERS = { "II" => %w[v V], "MM" => %w[n N] }.freeze
      MAGIC = 42
      HEADER_SIZE = 8
      ENTRY_SIZE = 12
      # EXIF data belongs to the start. The terminal waits while Ruby searches
      # it, and a file can have millions of segments.
      SEARCH_LIMIT = 1024 * 1024

      # Returns NORMAL when the data is damaged or tells nothing.
      def self.of(data) = new(data).value

      def initialize(data)
        @data = data.byteslice(0, SEARCH_LIMIT)
      end

      def value
        tiff = find_tiff
        found = read_tag(tiff) if tiff
        VALUES.cover?(found) ? found : NORMAL
      end

      private

      def find_tiff
        offset = 2
        while @data.getbyte(offset) == 0xFF
          offset += 1 while @data.getbyte(offset) == 0xFF
          marker, length = @data.byteslice(offset, 3).unpack("Cn")
          return if length.nil? || length < 2 || LAST_MARKERS.include?(marker)

          body = @data.byteslice(offset + 3, length - 2).b if marker == APP1
          return body.byteslice(EXIF.bytesize..) if body&.start_with?(EXIF) && body.bytesize == length - 2

          offset += length + 1
        end
      end

      def read_tag(tiff)
        short, long = BYTE_ORDERS[tiff.byteslice(0, 2)]
        return unless short

        magic, directory = tiff.unpack("x2#{short}#{long}") if tiff.bytesize >= HEADER_SIZE
        return unless magic == MAGIC && directory >= HEADER_SIZE

        count = tiff.byteslice(directory, 2)&.unpack1(short) || 0
        entries = tiff.byteslice(directory + 2, count * ENTRY_SIZE).to_s
        0.step(entries.bytesize - ENTRY_SIZE, ENTRY_SIZE) do |offset|
          tag, type, size, value = entries.unpack("#{short}2#{long}#{short}", offset:)
          return (value if type == SHORT && size == 1) if tag == TAG
        end
        nil
      end
    end
  end
end
