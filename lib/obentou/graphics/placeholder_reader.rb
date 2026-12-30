# frozen_string_literal: true

module Obentou
  module Graphics
    # Finds the placeholders in lines of text, and the placements they stand for.
    class PlaceholderReader
      # Neighbouring cells that show neighbouring parts of an image. +row+ is an
      # absolute line number.
      Block = Struct.new(:row, :col, :rows, :cols, :image_row, :image_col, :high_byte, :fg, :underline_color) do
        # Whether the next cell belongs to it too. What the cell does not say
        # follows from the one before.
        def continued_by?(numbers, style)
          image_row, image_col, high_byte = numbers
          style.fg == fg && style.underline_color == underline_color &&
            (image_row.nil? || image_row == self.image_row) &&
            (image_col.nil? || image_col == self.image_col + cols) &&
            (high_byte.nil? || high_byte == self.high_byte)
        end

        # Whether it shows what is under +above+, which begins in the same column.
        def continues?(above)
          row == above.row + above.rows && image_row == above.image_row + above.rows &&
            cols == above.cols && image_col == above.image_col && high_byte == above.high_byte &&
            fg == above.fg && underline_color == above.underline_color
        end

        def image_id = (high_byte << 24) | number(fg)
        def placement_id = number(underline_color)

        private

        # A color of the palette counts as its number.
        def number(color) = color.to_i & 0xFFFFFF
      end
      private_constant :Block

      CACHE_LIMIT = 16_384

      # Reads for the VirtualPlacements +virtual+.
      def initialize(virtual)
        @virtual = virtual
        @numbers = {} # What the text of a cell says. The next frame has the same cells.
      end

      # +first+ is the absolute number of the first line, and the size of a cell is in
      # pixels. A program can write a placeholder in every cell, and each could be a
      # picture of its own, so there is a limit.
      def placements(lines, first, cell_width, cell_height)
        blocks(lines, first).lazy.filter_map do |block|
          @virtual.find(block.image_id, block.placement_id)&.part(block, cell_width, cell_height)
        end.first(Screen::PLACEMENT_COUNT_LIMIT)
      end

      private

      # Whole images are drawn at once, since pieces could show a seam.
      def blocks(lines, first)
        above = {} # The blocks that reach the line before, by their column.
        lines.each_with_index.flat_map do |line, index|
          known = above
          above = {}
          blocks_of(line, first + index).reject do |block|
            upper = known[block.col]
            joined = upper && block.continues?(upper)
            upper.rows += 1 if joined
            above[block.col] = joined ? upper : block
            joined
          end
        end
      end

      def blocks_of(line, row)
        styles = line.styles
        found = []
        block = nil
        line.chars.each_with_index do |char, x|
          # Most cells are plain text, and this runs for each of them.
          next block = nil if char.is_a?(Integer) && char != Placeholder::CODEPOINT

          numbers = @numbers.fetch(char) { remember(char) }
          next block = nil unless numbers
          next block.cols += 1 if block&.continued_by?(numbers, styles[x])

          style = styles[x]
          image_row, image_col, high_byte = numbers
          found << block = Block.new(row, x, 1, 1, image_row || 0, image_col || 0, high_byte || 0, style.fg,
                                     style.underline_color)
        end
        found
      end

      def remember(char)
        @numbers.clear if @numbers.size >= CACHE_LIMIT
        @numbers[char] = Placeholder.numbers(char)
      end
    end
  end
end
