# frozen_string_literal: true

module Obentou
  module Graphics
    # The virtual placements of all images in a Store. An image has one for each
    # placement id, and 0 is one of those.
    class VirtualPlacements
      attr_reader :size

      def initialize = clear

      def clear
        @images = {} # By the id of the image, and then by that of the placement.
        @size = 0
      end

      def empty? = @size.zero?
      def used?(image_id) = @images.key?(image_id)
      def image_ids = @images.keys

      # Without a placement id, any one of the image will do.
      def find(image_id, id)
        placements = @images[image_id] or return
        id.zero? ? placements[0] || placements.first.last : placements[id]
      end

      def add(image, id, cols:, rows:, source:)
        delete(image.id, id)
        (@images[image.id] ||= {})[id] = VirtualPlacement.new(image:, id:, cols:, rows:, source:)
        @size += 1
        delete(*oldest) if @size > Screen::PLACEMENT_COUNT_LIMIT
      end

      # Returns whether there was one.
      def delete(image_id, id)
        placements = @images[image_id]
        return false unless placements&.delete(id)

        @images.delete(image_id) if placements.empty?
        @size -= 1
        true
      end

      # Returns whether there was one.
      def delete_all(image_id)
        placements = @images.delete(image_id) or return false
        @size -= placements.size
        true
      end

      private

      def oldest
        image_id, placements = @images.first
        [image_id, placements.first.first]
      end
    end
  end
end
