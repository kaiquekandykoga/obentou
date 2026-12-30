# frozen_string_literal: true

module Obentou
  module Input
    # Text that the user marked with the mouse. Rows are kept as absolute line
    # numbers, so the selection stays on its text while the screen scrolls. While
    # it follows the screen, it also goes with rows that get other numbers.
    #
    # In a pane, it has only the text of that one, and columns are the ones of the pane.
    class Selection
      WORD = %r{[[:word:]\-./~:@%+?=&\#]}

      # +x+ and +y+ are visible cells. +mode+ is :cell, :word, :line, or :block for a
      # rectangle.
      def initialize(screen, x, y, mode: :cell, pane: nil)
        @screen = screen
        @area = pane || screen # What has the lines.
        @left = pane&.left || 0
        @mode = mode
        @anchor = @head = position(x, y)
        @bounds = nil
        @extended = %i[word line].include?(mode)
        @lost = false
      end

      # Selects from one position, as [absolute row, column], up to another one. The
      # columns can be past the last one, as those of blanks that were not wrapped.
      def self.between(screen, from, to)
        new(screen, 0, 0).tap { |selection| selection.send(:select, from, to) }
      end

      def extend_to(x, y)
        @head = position(x, y)
        @bounds = nil
        @extended = true
      end

      def follow = @screen.follower = self
      def unfollow = @screen.follower = nil

      # Called by the screen, see Screen::Following. When the ends do not stay as they
      # are to each other, there would be other text between them.
      def move(&)
        return if @lost

        ends = empty? ? [@anchor, @head] : bounds
        counts = ends.zip(ends.map(&)).map { |before, after| after && (after[0] - before[0]) }
        return @lost = true unless counts.first && counts.uniq.size == 1

        shift(counts.first) unless counts.first.zero?
      end

      def empty? = !@extended || @lost
      # A selection whose text is gone is nowhere.
      def on?(screen) = !@lost && @screen.equal?(screen)

      def text
        return "" if empty?

        first, last = bounds
        (first[0]..last[0]).map do |row|
          line = @area.line_at(row) or next ""
          from, count = cells(row, first, last)
          next "#{line.text(from, count).rstrip}\n" if !line.wrapped || row == last[0] || @mode == :block

          line.text(from, line.gap? ? count - 1 : count)
        end.join.chomp
      end

      # The selected cells on the screen, as [row, column, count].
      def visible_ranges
        return [] if empty?

        first, last = bounds
        top = @screen.viewport_top
        rows = ([first[0], top].max..[last[0], top + @screen.rows - 1].min)
        rows.filter_map do |row|
          from, count = cells(row, first, last)
          from += @left
          count = [count, @screen.cols - from].min
          [row - top, from, count] if count.positive?
        end
      end

      private

      def select(from, to)
        cols = @screen.cols
        @anchor = [from[0], [from[1], cols].min]
        # Before the first column is the end of the row above.
        @head = to[1].zero? ? [to[0] - 1, cols - 1] : [to[0], [to[1], cols].min - 1]
        @bounds = nil
        @extended = !(@anchor <=> @head).positive?
      end

      # The whole of a word or a line is moved too: looking for it again takes long
      # when it fills the history, and a program can scroll many times.
      def shift(count)
        moved = ->((row, column)) { [row + count, column] }
        @anchor = moved.call(@anchor)
        @head = moved.call(@head)
        @bounds = @bounds&.map(&moved)
      end

      def position(x, y)
        top = @area.viewport_top
        [(@screen.viewport_top + y).clamp(top, top + @area.rows - 1), (x - @left).clamp(0, @area.cols - 1)]
      end

      # Kept, because a word or a line can go on over the whole history, and
      # every frame needs this.
      def bounds = @bounds ||= find_bounds(*[@anchor, @head].sort)

      def find_bounds(first, last)
        case @mode
        when :line then [[line_start(first[0]), 0], [line_end(last[0]), @area.cols - 1]]
        when :word then [word_start(*first), word_end(*last)]
        when :block then [[first[0], [first[1], last[1]].min], [last[0], [first[1], last[1]].max]]
        else [first, last]
        end
      end

      def cells(row, first, last)
        block = @mode == :block
        from = block || row == first[0] ? first[1] : 0
        to = block || row == last[0] ? last[1] : @area.cols - 1
        if (line = @area.line_at(row))
          from -= 1 if line.spacer?(from)
          to += 1 if to + 1 < @area.cols && line.spacer?(to + 1)
        end
        [from, to - from + 1]
      end

      def line_start(row)
        row -= 1 while @area.line_at(row - 1)&.wrapped
        row
      end

      def line_end(row)
        row += 1 while @area.line_at(row)&.wrapped && @area.line_at(row + 1)
        row
      end

      def word_start(row, x)
        line = @area.line_at(row)
        return [row, x] unless line && word?(line, x)

        loop do
          x -= 1 while x.positive? && word?(line, x - 1)
          line = @area.line_at(row - 1)
          return [row, x] unless x.zero? && line&.wrapped && word?(line, last_cell(line))

          row -= 1
          x = last_cell(line)
        end
      end

      def word_end(row, x)
        line = @area.line_at(row)
        return [row, x] unless line && word?(line, x)

        loop do
          last = last_cell(line)
          x += 1 while x < last && word?(line, x + 1)
          line = (@area.line_at(row + 1) if line.wrapped)
          return [row, x] unless x == last && line && word?(line, 0)

          row += 1
          x = 0
        end
      end

      # The last one with text: a wide character can leave the one after it empty.
      def last_cell(line) = line.size - (line.gap? ? 2 : 1)

      def word?(line, x) = line.text(line.spacer?(x) ? x - 1 : x, 1).match?(WORD)
    end
  end
end
