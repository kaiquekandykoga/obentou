# frozen_string_literal: true

module Obentou
  module Gpu
    # Text can cut an image into parts that still lie as in the whole one, such as
    # those around a pane of tmux. Where they meet, an enlarged image blends the
    # pixels of both. If every part knew only its own, the edge would be visible.
    module ImageParts
      # In cells, and much less than a pixel: only rounding makes such differences.
      DIGITS = 4

      class << self
        # The part of the image, as in Placement#source, that a placement and all
        # that belong to it show together. Only for those that are not alone.
        def bounds(placements)
          found = {}.compare_by_identity
          parts = placements.select { |placement| placement.source && !placement.erasable }
          return found if parts.size < 2

          parts.group_by { |part| position(part) }.each_value do |group|
            next if group.one?

            bounds = surrounding(group.map(&:source))
            group.each { |part| found[part] = bounds }
          end
          found
        end

        private

        # Where the whole image would begin and end, in cells.
        def position(part)
          x, y, width, height = part.source
          across = part.width.fdiv(width)
          down = part.height.fdiv(height)
          left = part.col + part.inset_x - (x * across)
          top = part.row + part.inset_y - (y * down)
          [part.image.object_id, part.z, *[left, top, left + (part.image.width * across),
                                           top + (part.image.height * down)].map { |edge| edge.round(DIGITS) }]
        end

        def surrounding(sources)
          left, top = sources.map { |source| source.first(2) }.transpose.map(&:min)
          right, bottom = sources.map { |x, y, width, height| [x + width, y + height] }.transpose.map(&:max)
          [left, top, right - left, bottom - top]
        end
      end
    end
  end
end
