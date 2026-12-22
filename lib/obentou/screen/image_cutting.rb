# frozen_string_literal: true

module Obentou
  class Screen
    # A program can cut an image into a piece for every other cell.
    PLACEMENT_COUNT_LIMIT = 1024

    # As in xterm, text replaces the parts of an image that it is written over.
    # Kitty images are not erasable: they stay until the program deletes them.
    module ImageCutting
      private

      # Takes +count+ cells of the cursor's row out of the images. This runs for
      # every text while an image is shown, so it only allocates to cut one.
      def cut_images(x, count)
        line = @base + @y
        return unless image_to_cut?(line, x, count)

        # The pieces keep the place of their image in the drawing order.
        @placements = @placements.flat_map do |placement|
          placement.erasable ? placement.without(line, x, count) : placement
        end
        limit_pieces
      end

      # Erases the images in +rows+ of the screen. Those of +kitty+ only go when
      # nothing else of them is on the screen: they have no parts.
      def erase_images(rows, kitty:)
        return if @placements.empty?

        first = @base + rows.min
        last = @base + rows.max
        @placements = @placements.flat_map do |placement|
          next placement unless placement.covers?(first..last)
          next [rows_of(placement, 0, first - 1), rows_of(placement, last + 1)].compact if placement.erasable

          kitty && !shown_beside?(placement, first, last) ? [] : placement
        end
        limit_pieces
      end

      def shown_beside?(placement, first, last)
        lowest = [placement.last_row, @base + @rows - 1].min
        placement.row.between?(@base, first - 1) || lowest > last
      end

      # Moves the images on the rows from +from+ to the lower margin, and cuts off
      # what leaves them.
      def move_placements(from, count)
        return if @placements.empty?

        first = @base + from
        last = @base + @bottom
        @placements = @placements.flat_map do |placement|
          next placement unless placement.covers?(first..last)

          # An image that is placed at the lower margin reaches over it until it
          # has scrolled the region.
          move_rows(placement, first, count.negative? ? Float::INFINITY : last, count)
        end
        limit_pieces
      end

      # As kitty says, only an image that is completely between the margins moves.
      # An erasable one is like text: each of its rows moves or stays.
      def move_rows(placement, first, last, count)
        moving = rows_of(placement, first, last)
        return placement unless placement.erasable || moving.equal?(placement)

        staying = [rows_of(placement, 0, first - 1), rows_of(placement, last + 1)]
        if moving
          moving.row += count
          moving = rows_of(moving, first, last)
        end
        [staying[0], moving, staying[1]].compact
      end

      # The part of an image on the absolute lines from +first+ to +last+, or nil.
      def rows_of(placement, first, last = Float::INFINITY)
        [first - 1, last + 1].reduce(placement) do |part, line|
          part&.without(line, part.col, part.cols)&.find { |piece| piece.row.between?(first, last) }
        end
      end

      def limit_pieces
        drop_lost_placements
        excess = @placements.size - PLACEMENT_COUNT_LIMIT
        @placements.shift(excess) if excess.positive?
      end

      # Forgets the images above the history, and pieces below the screen.
      def drop_lost_placements
        return if @placements.empty?

        lines = ((@base - @history.size)..(@base + @rows - 1))
        @placements.select! { |placement| placement.covers?(lines) }
      end

      def image_to_cut?(line, x, count)
        @placements.any? { |placement| placement.erasable && placement.overlaps?(line, x, count) }
      end
    end
  end
end
