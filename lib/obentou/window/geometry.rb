# frozen_string_literal: true

module Obentou
  class Window
    # Where a window is, in points. The position is that of its content, without
    # the title bar, and nil when it is not known.
    class Geometry < Data.define(:x, :y, :width, :height, :fullscreen)
      SMALLEST = [100, 50].freeze
      # More than any display has, and little enough for every system.
      LARGEST = [16_384, 16_384].freeze

      # Returns the geometry with which the window is wholly inside one of the
      # areas, given as [x, y, width, height]: the one that has the largest part
      # of it, or else the middle of the first. Without areas it has no position.
      # The values can be anything, as they may come from a damaged file.
      def fit(areas)
        return resized(LARGEST).with(x: nil, y: nil) if areas.empty?

        area = areas.max_by { |candidate| overlap(candidate) }
        return resized(area.last(2)).moved_into(area) if overlap(area).positive?

        resized(areas.first.last(2)).centered_in(areas.first)
      end

      protected

      def moved_into(area)
        left, top, area_width, area_height = area
        right = [left, left + area_width - width].max
        bottom = [top, top + area_height - height].max
        with(x: x.clamp(left, right), y: y.clamp(top, bottom))
      end

      def centered_in(area)
        left, top, area_width, area_height = area
        with(x: left + ((area_width - width) / 2), y: top + ((area_height - height) / 2)).moved_into(area)
      end

      private

      def resized(limits)
        width, height = [self.width, self.height].zip(limits, SMALLEST).map do |length, limit, smallest|
          length.clamp(smallest, [limit, smallest].max)
        end
        with(width:, height:)
      end

      def overlap(area)
        left, top, area_width, area_height = area
        smallest_width, smallest_height = SMALLEST
        shared(x, [width, smallest_width].max, left, area_width) *
          shared(y, [height, smallest_height].max, top, area_height)
      end

      def shared(start, length, other_start, other_length)
        ([start + length, other_start + other_length].min - [start, other_start].max).clamp(0..)
      end
    end
  end
end
