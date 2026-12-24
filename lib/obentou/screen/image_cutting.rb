# frozen_string_literal: true

module Obentou
  class Screen
    # A program can cut an image into a piece for every other cell.
    PLACEMENT_COUNT_LIMIT = 1024

    # As in xterm, text replaces the parts of an image that it is written over.
    # Kitty images are not erasable: they stay until the program deletes them.
    module ImageCutting
      private

      # Takes +count+ cells of a row out of the images. This runs for every text
      # while an image is shown, so it only allocates to cut one.
      def cut_images(x, count, row = @y)
        line = @base + row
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
          next beside(placement, first, last) if placement.erasable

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

          # A kitty image that is placed at the lower margin reaches over it until
          # it has scrolled the region. Erasable ones are placed after that.
          reaching = count.negative? && !placement.erasable
          move_rows(placement, first, reaching ? Float::INFINITY : last, count)
        end
        limit_pieces
      end

      # As kitty says, only an image that is completely between the margins moves.
      # An erasable one is like text: each of its rows moves or stays.
      def move_rows(placement, first, last, count)
        moving = placement.part_on(first, last)
        return placement unless placement.erasable || moving.equal?(placement)

        staying = beside(placement, first, last)
        return staying unless moving

        moving.row += count
        [*staying, moving.part_on(first, last)].compact
      end

      # The parts of an image above and below some absolute lines.
      def beside(placement, first, last)
        [placement.part_on(0, first - 1), placement.part_on(last + 1, Float::INFINITY)].compact
      end

      # Moves what is below a region at the top of the screen down by +count+
      # lines, before the region goes into the history and the screen follows it:
      # so it stays where it is shown. Kitty images are not cut.
      def keep_placements_below_region(count)
        below = @base + @bottom + 1
        if @placements.any? { |placement| crosses?(placement, below) }
          @placements = @placements.flat_map do |placement|
            next placement unless crosses?(placement, below)

            [placement.part_on(0, below - 1), placement.part_on(below, Float::INFINITY)].compact
          end
          limit_pieces
        end
        @placements.each { |placement| placement.row += count if placement.row >= below }
      end

      def crosses?(placement, line) = placement.erasable && placement.row < line && placement.last_row >= line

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
