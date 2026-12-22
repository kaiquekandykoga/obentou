# frozen_string_literal: true

module Obentou
  module Font
    # Coverage (1 byte per pixel) or premultiplied RGBA pixels. +left+ and
    # +top+ are the distances from the origin on the baseline.
    Bitmap = Data.define(:width, :height, :left, :top, :pixels, :color) do
      def channels = color ? 4 : 1
      def empty? = width.zero? || height.zero?

      # Shrinks the bitmap to fit in a box and keeps its proportions.
      def fit(max_width, max_height)
        scale = [max_width.fdiv(width), max_height.fdiv(height), 1.0].min
        return self if scale >= 1.0

        resize([(width * scale).round, 1].max, [(height * scale).round, 1].max)
      end

      private

      def resize(new_width, new_height)
        bytes = pixels.bytes
        columns = spans(width, new_width)
        output = spans(height, new_height).flat_map do |rows|
          columns.flat_map { |span| average(bytes, span, rows) }
        end
        with(width: new_width, height: new_height, left: left * new_width / width, top: top * new_height / height,
             pixels: output.pack("C*"))
      end

      # The source pixels that each target pixel covers.
      def spans(from, to)
        Array.new(to) do |index|
          first = index * from / to
          (first...[(index + 1) * from / to, first + 1].max)
        end
      end

      def average(bytes, columns, rows)
        size = channels
        sums = [0] * size
        rows.each do |y|
          columns.each do |x|
            offset = ((y * width) + x) * size
            size.times { |channel| sums[channel] += bytes[offset + channel] }
          end
        end
        count = columns.size * rows.size
        sums.map { |sum| sum / count }
      end
    end
  end
end
