# frozen_string_literal: true

require_relative "image_index"

module Obentou
  class Screen
    # A program can cut an image into a piece for every other cell.
    PLACEMENT_COUNT_LIMIT = 1024

    # As in xterm, text replaces the parts of an image that it is written over.
    # Kitty images are not erasable: they stay until the program deletes them.
    module ImageCutting
      # In drawing order. Who asks for them can change them, so that ends what is
      # known about them. The screen itself uses the variable.
      def placements
        forget_images
        @placements
      end

      private

      # Every change of an image has to call this.
      def forget_images = @image_index = nil
      def image_index = @image_index ||= ImageIndex.new(@placements)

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

      # Takes the cells around the protected ones out of the images. Images can lie
      # over all of those, and then this would look at every gap for every image.
      def cut_images_around_protected(x, count, row)
        line = @lines[row]
        change = [@base, x, count, line.gaps]
        index = image_index
        return if index.spared?(row, change)

        line.each_gap(x, count) { |first, size| cut_images(first, size, row) }
        index.spare(row, change)
      end

      # Erases the images in +rows+ of the screen. Those of +kitty+ only go when
      # nothing else of them is on the screen: they have no parts.
      def erase_images(rows, kitty:)
        return if @placements.empty?

        first = @base + rows.min
        last = @base + rows.max
        change_images(:erase, [first, last, kitty, @base]) do |placement|
          next placement unless placement.covers?(first..last)
          next beside(placement, first, last) if placement.erasable

          kitty && !shown_beside?(placement, first, last) ? [] : placement
        end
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
        change_images(:move, [first, last, count.negative?, @left, @right]) do |placement|
          next placement unless placement.covers?(first..last) && scrolls_with_cells?(placement)

          # A kitty image that is placed at the lower margin reaches over it until
          # it has scrolled the region. Erasable ones are placed after that.
          reaching = count.negative? && !placement.erasable
          move_rows(placement, first, reaching ? Float::INFINITY : last, count)
        end
      end

      # Replaces every image by what the block makes of it: the same object when it
      # leaves it alone, or an array of new ones. When it leaves all of them alone,
      # the same +change+ is not tried again before an image has changed.
      def change_images(kind, change)
        return if image_index.spared?(kind, change)

        changed = false
        placements = @placements.flat_map do |placement|
          result = yield(placement)
          changed ||= !result.equal?(placement)
          result
        end
        return image_index.spare(kind, change) unless changed

        @placements = placements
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
        return if image_index.last_row < below

        if @placements.any? { |placement| crosses?(placement, below) }
          @placements = @placements.flat_map do |placement|
            next placement unless crosses?(placement, below)

            [placement.part_on(0, below - 1), placement.part_on(below, Float::INFINITY)].compact
          end
          limit_pieces
        end
        @placements.each { |placement| placement.row += count if placement.row >= below }
        forget_images
      end

      def crosses?(placement, line) = placement.erasable && placement.row < line && placement.last_row >= line

      def relocate_placements(reflow, first)
        @placements.each do |placement|
          index = placement.row - first
          next if index.negative?

          row, placement.col = reflow.locate(index, placement.col)
          placement.row = first + row
        end
      end

      def limit_pieces
        forget_images
        drop_lost_placements
        excess = @placements.size - PLACEMENT_COUNT_LIMIT
        return unless excess.positive?

        @placements.shift(excess)
        forget_images
      end

      # Forgets the images above the history, and pieces below the screen.
      def drop_lost_placements
        lines = ((@base - @history.size)..(@base + @rows - 1))
        return if @placements.empty? || image_index.all_between?(lines.begin, lines.end)

        @placements.select! { |placement| placement.covers?(lines) }
        forget_images
      end

      def image_to_cut?(line, x, count)
        image_index.erasable_on(line).any? { |placement| placement.overlaps?(line, x, count) }
      end
    end
  end
end
