# frozen_string_literal: true

module Obentou
  class Terminal
    # Where the cursor can go, and what scrolls. In origin mode, positions count
    # from the margins.
    module Margins
      private

      def scroll_region(params)
        top, bottom = margins(params, rows)
        return if top >= bottom

        @screen.set_region(top, bottom)
        move_cursor(0, 0)
      end

      # DECSLRM, or saves the cursor: the mode DECLRMM decides what this means.
      def side_margins_or_save_cursor(params)
        return save_cursor unless mode?(:side_margins)

        left, right = margins(params, cols)
        return if left >= right

        @screen.set_side_margins(left, right)
        move_cursor(0, 0)
      end

      def margins(params, size)
        last = params[1].to_i
        [count(params) - 1, (last.zero? ? size : [last, size].min) - 1]
      end

      # The screens share the mode, so none of them can keep its margins without it.
      def reset_side_margins = [@primary, @alternate].each(&:reset_side_margins)

      def move_cursor(x, y)
        if mode?(:origin)
          x = (x + @screen.left).clamp(@screen.left, @screen.right)
          y = (y + @screen.top).clamp(@screen.top, @screen.bottom)
        end
        @screen.move_to(x, y)
      end

      # The position as programs count it: see #move_cursor.
      def reported_row = mode?(:origin) ? @screen.y - @screen.top : @screen.y
      def reported_column = mode?(:origin) ? @screen.x - @screen.left : @screen.x

      # A program can restore a cursor that is outside of the margins.
      def cursor_report = "#{[reported_row, 0].max + 1};#{[reported_column, 0].max + 1}"
    end
  end
end
