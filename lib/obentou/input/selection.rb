# frozen_string_literal: true

module Obentou
  module Input
    # Text that the user marked with the mouse. Rows are kept as absolute line
    # numbers, so the selection stays on its text while the screen scrolls.
    class Selection
      WORD = %r{[[:word:]\-./~:@%+?=&\#]}

      # +x+ and +y+ are visible cells. +mode+ is :cell, :word or :line.
      def initialize(screen, x, y, mode: :cell)
        @screen = screen
        @mode = mode
        @anchor = @head = position(x, y)
        @extended = mode != :cell
      end

      def extend_to(x, y)
        @head = position(x, y)
        @extended = true
      end

      def empty? = !@extended
      def on?(screen) = @screen.equal?(screen)

      def text
        return "" if empty?

        first, last = bounds
        (first[0]..last[0]).map do |row|
          line = @screen.line_at(row) or next ""
          from, count = cells(row, first, last)
          next "#{line.text(from, count).rstrip}\n" unless line.wrapped && row < last[0]

          line.text(from, line.gap? ? count - 1 : count)
        end.join.chomp
      end

      # The selected cells on the screen, as [row, column, count].
      def visible_ranges
        return [] if empty?

        first, last = bounds
        top = @screen.viewport_top
        rows = ([first[0], top].max..[last[0], top + @screen.rows - 1].min)
        rows.map { |row| [row - top, *cells(row, first, last)] }
      end

      private

      def position(x, y)
        [@screen.viewport_top + y.clamp(0, @screen.rows - 1), x.clamp(0, @screen.cols - 1)]
      end

      def bounds
        first, last = [@anchor, @head].sort
        case @mode
        when :line then [[first[0], 0], [last[0], @screen.cols - 1]]
        when :word then [[first[0], word_edge(*first, -1)], [last[0], word_edge(*last, 1)]]
        else [first, last]
        end
      end

      def cells(row, first, last)
        from = row == first[0] ? first[1] : 0
        to = row == last[0] ? last[1] : @screen.cols - 1
        if (line = @screen.line_at(row))
          from -= 1 if line.spacer?(from)
          to += 1 if to + 1 < @screen.cols && line.spacer?(to + 1)
        end
        [from, to - from + 1]
      end

      def word_edge(row, x, step)
        line = @screen.line_at(row) or return x
        return x unless word?(line, x)

        x += step while (x + step).between?(0, @screen.cols - 1) && word?(line, x + step)
        x
      end

      def word?(line, x) = line.spacer?(x) || line.text(x, 1).match?(WORD)
    end
  end
end
