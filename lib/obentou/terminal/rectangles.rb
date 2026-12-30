# frozen_string_literal: true

module Obentou
  class Terminal
    # Sequences that change a rectangle of cells. Its sides are the parameters top,
    # left, bottom and right. As in xterm, sides that are too far are moved to the
    # edge of the screen, or in origin mode to the margins.
    module Rectangles
      # What DECFRA can fill with.
      FILL_CODES = [32..126, 160..255].freeze

      private

      def fill_rectangle(params)
        code, *sides = params
        return unless FILL_CODES.any? { |codes| codes.cover?(code) }

        columns, rows = rectangle(sides)
        @screen.fill_rectangle(columns, rows, code, @style) if columns
      end

      def erase_rectangle(params, selective: false)
        columns, rows = rectangle(params)
        @screen.erase_rectangle(columns, rows, @style.erased, selective:) if columns
      end

      def erase_rectangle_selectively(params) = erase_rectangle(params, selective: true)

      # There is only one page, so the numbers of pages mean nothing.
      def copy_rectangle(params)
        columns, rows = rectangle(params)
        return unless columns

        x = side(params[6], column_limits, 1)
        y = side(params[5], row_limits, 1)
        columns = columns.begin..[columns.end, columns.begin + column_limits.end - x].min
        rows = rows.begin..[rows.end, rows.begin + row_limits.end - y].min
        @screen.copy_rectangle(columns, rows, x, y)
      end

      # The ranges of its columns and rows, or nil when it has none.
      def rectangle(sides)
        top, left, bottom, right = sides
        columns = side(left, column_limits, 1)..side(right, column_limits, cols)
        rows = side(top, row_limits, 1)..side(bottom, row_limits, self.rows)
        [columns, rows] if columns.any? && rows.any?
      end

      def side(number, limits, default)
        number = default if number.nil? || number.zero?
        (limits.begin + number - 1).clamp(limits)
      end

      def column_limits = mode?(:origin) ? (@screen.left..@screen.right) : (0..(cols - 1))
      def row_limits = mode?(:origin) ? (@screen.top..@screen.bottom) : (0..(rows - 1))
    end
  end
end
