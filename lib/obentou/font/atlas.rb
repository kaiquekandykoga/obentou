# frozen_string_literal: true

module Obentou
  module Font
    # Packs bitmaps into rows ("shelves") of one square texture.
    class Atlas
      # Keeps neighbours apart when the texture is filtered.
      PADDING = 1

      attr_reader :size, :channels

      def initialize(size:, channels:)
        @size = size
        @channels = channels
        @uploads = []
        clear
      end

      def clear
        @uploads.clear
        @x = @y = @shelf_height = 0
      end

      # Returns the position of the new bitmap, or nil when there is no room.
      def add(width, height, pixels)
        same_shelf = @x + width <= @size
        return if width > @size || (same_shelf ? @y : @y + @shelf_height) + height > @size

        start_shelf unless same_shelf
        position = [@x, @y]
        @uploads << [@x, @y, width, height, pixels]
        @x += width + PADDING
        @shelf_height = [@shelf_height, height + PADDING].max
        position
      end

      # The bitmaps added since the last call, for the renderer.
      def take_uploads
        uploads = @uploads
        @uploads = []
        uploads
      end

      private

      def start_shelf
        @x = 0
        @y += @shelf_height
        @shelf_height = 0
      end
    end
  end
end
