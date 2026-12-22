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
        drop_old_placements # The upper piece can lie above the history.
        excess = @placements.size - PLACEMENT_COUNT_LIMIT
        @placements.shift(excess) if excess.positive?
      end

      def image_to_cut?(line, x, count)
        @placements.any? { |placement| placement.erasable && placement.overlaps?(line, x, count) }
      end
    end
  end
end
