# frozen_string_literal: true

module Obentou
  module Graphics
    # An image that only shows where the text has placeholders for it. It fills a box
    # of +cols+ and +rows+ as far as its proportions allow, in the middle of it.
    # +source+ is the part of the image to show, in pixels: [x, y, width, height].
    VirtualPlacement = Data.define(:image, :id, :cols, :rows, :source)

    class VirtualPlacement
      # As in kitty, the image is over the background of its text and under the cursor.
      Z = -1

      # The placement for a block of placeholders, or nil when the image does not
      # reach into it. The size of a cell is in pixels.
      def part(block, cell_width, cell_height)
        left, top, source_width, source_height = source
        scale = [(cols * cell_width).fdiv(source_width), (rows * cell_height).fdiv(source_height)].min
        # How many pixels of the image are in a cell.
        across = cell_width / scale
        down = cell_height / scale
        x, width, skipped_x = visible(block.image_col, block.cols, cols, source_width / across)
        y, height, skipped_y = visible(block.image_row, block.rows, rows, source_height / down)
        return if width < SMALLEST_PIECE || height < SMALLEST_PIECE

        begin_at(block, x, y, cell_width, cell_height, width:, height:, source:
          [left + (skipped_x * across), top + (skipped_y * down), width * across, height * down])
      end

      private

      # +x+ and +y+ are in cells, and need not be whole.
      def begin_at(block, x, y, cell_width, cell_height, width:, height:, source:)
        col, inset_x = whole_cells(x)
        row, inset_y = whole_cells(y)
        Placement.new(image:, id:, z: Z, source:, row: block.row + row, col: block.col + col,
                      cols: count_cells(inset_x + width), rows: count_cells(inset_y + height),
                      width:, height:, inset_x:, inset_y:,
                      offset_x: (inset_x * cell_width).round, offset_y: (inset_y * cell_height).round)
      end

      # For +length+ cells of an image in the middle of +size+ cells: where it begins
      # in those from +start+ on, how much of it they show, and how much is before them.
      def visible(start, count, size, length)
        inset = (size - length) / 2
        first = [start, inset].max
        [first - start, [start + count, inset + length].min - first, first - inset]
      end

      def whole_cells(length)
        cells = (length + SMALLEST_PIECE).floor
        [cells, [length - cells, 0].max]
      end

      def count_cells(length) = (length - SMALLEST_PIECE).ceil
    end
  end
end
