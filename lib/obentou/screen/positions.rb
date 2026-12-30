# frozen_string_literal: true

module Obentou
  class Screen
    # Where the cursor is, in a form that can bring it back there.
    module Positions
      # Where the cursor was when a program saved it: see #position.
      attr_accessor :saved_position

      # Like xterm, this also saves whether a wrap is pending.
      def save_position = @saved_position = position

      # Takes over the cursor and the margins of another screen of the same size: as
      # in xterm, both belong to the terminal.
      def continue_at(other)
        set_region(other.top, other.bottom)
        set_side_margins(other.left, other.right)
        self.position = other.position
      end

      # The column is behind the last one while a wrap is pending there. Another
      # column can follow the right margin, so the position tells it in a third value.
      def position
        return [@x, @y, true] if pending_wrap && @x < @cols - 1

        [next_x, @y]
      end

      def restore_position = self.position = @saved_position

      # Whether the cursor is still where it was saved. A wrap that was pending then
      # can be cancelled now.
      def at_saved_position?
        x, y = @saved_position
        @x == [x, @cols - 1].min && @y == y
      end

      private

      def position=(position)
        x, y, pending = position
        place(x, y, pending:)
      end
    end
  end
end
