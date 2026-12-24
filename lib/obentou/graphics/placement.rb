# frozen_string_literal: true

module Obentou
  module Graphics
    # In cells, and much less than a pixel: only rounding makes such parts.
    SMALLEST_PIECE = 1e-6

    # An image shown on the grid. +row+ is an absolute line number (see
    # Screen#base), so a placement moves together with the text around it.
    # +width+ and +height+ are in cells. +source+ is the part of the image to
    # show, in pixels: [x, y, width, height], or nil for all of it.
    # The image begins at +offset_x+ and +offset_y+ inside its first cell, in
    # pixels. +inset_x+ and +inset_y+ are the same in cells.
    # Text replaces the parts of an +erasable+ image that it is written over.
    Placement = Struct.new(:image, :row, :col, :cols, :rows, :source, :width, :height, :offset_x, :offset_y,
                           :inset_x, :inset_y, :z, :id, :erasable, keyword_init: true) do
      def initialize(**)
        super
        self.z ||= 0
        self.id ||= 0
        self.offset_x ||= 0
        self.offset_y ||= 0
        self.inset_x ||= 0
        self.inset_y ||= 0
        self.erasable ||= false
      end

      def last_row = row + rows - 1

      def covers?(rows) = row <= rows.end && last_row >= rows.begin

      # Whether the cells of +other+ are all covered by this placement.
      def encloses?(other)
        row <= other.row && last_row >= other.last_row && col <= other.col && col + cols >= other.col + other.cols
      end

      def overlaps?(line, first, count)
        count.positive? && line.between?(row, last_row) && first < col + cols && first + count > col
      end

      # Takes +count+ cells of the absolute line +line+ out of an erasable
      # placement. Returns placements that show the rest where it was.
      def without(line, first, count)
        return [self] unless overlaps?(line, first, count)

        y = line - row
        left = first - col
        right = left + count
        [piece(0, 0, cols, y), piece(0, y, left, 1), piece(right, y, cols - right, 1),
         piece(0, y + 1, cols, rows - y - 1)].compact
      end

      # The part on the absolute lines from +first+ to +last+, or nil.
      def part_on(first, last)
        return self if row >= first && last_row <= last

        top = [first - row, 0].max
        piece(0, top, cols, [last - row + 1, rows].min - top)
      end

      private

      # The part that starts at the cell +x+, +y+ of this placement, or nil
      # when it shows nothing: the image can end inside its last cell.
      def piece(x, y, cols, rows)
        skipped_x, visible_width = visible_part(x, cols, inset_x, width)
        skipped_y, visible_height = visible_part(y, rows, inset_y, height)
        return if visible_width < SMALLEST_PIECE || visible_height < SMALLEST_PIECE

        left, top, source_width, source_height = source || [0, 0, image.width, image.height]
        scale_x = source_width.fdiv(width)
        scale_y = source_height.fdiv(height)
        dup.tap do |piece|
          piece.row += y
          piece.col += x
          piece.cols = cols
          piece.rows = rows
          piece.width = visible_width
          piece.height = visible_height
          piece.offset_x = piece.inset_x = 0 if x.positive?
          piece.offset_y = piece.inset_y = 0 if y.positive?
          piece.source = [left + (skipped_x * scale_x), top + (skipped_y * scale_y),
                          visible_width * scale_x, visible_height * scale_y]
        end
      end

      # How much of the image is before +count+ cells from the cell +start+, and
      # how much is in them. Only the first cell has the empty part.
      def visible_part(start, count, inset, length)
        return [0, [count - inset, length].min] if start.zero?

        skipped = start - inset
        [skipped, [count, length - skipped].min]
      end
    end
  end
end
