# frozen_string_literal: true

module Obentou
  class Screen
    # Tells one object outside of the screen, such as the selection, where rows go.
    module Following
      # An object that keeps absolute positions, or nil. When rows get other numbers,
      # the screen calls its method +move+ with a block, which returns the new place
      # of an [absolute row, column], or nil when the text there was deleted. A row
      # keeps its number when the whole screen scrolls into the history.
      attr_writer :follower

      private

      # The rows from +from+ to the lower margin move, and some leave them.
      def move_follower(from, count)
        rows = (@base + from)..(@base + @bottom)
        @follower.move do |position|
          row, column = position
          next position unless rows.cover?(row)

          [row + count, column] if rows.cover?(row + count)
        end
      end

      # The rows below the scroll region stay on the screen while those in it go to
      # the history.
      def push_follower(count)
        below = @base + @bottom
        @follower.move { |position| position[0] > below ? [position[0] + count, position[1]] : position }
      end
    end
  end
end
