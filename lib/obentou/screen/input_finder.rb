# frozen_string_literal: true

module Obentou
  class Screen
    # Finds the place of a command that a shell printed without a mark.
    class InputFinder
      # A program can ask for a search with every few bytes.
      ROW_LIMIT = 1000
      BLANK = 32

      # Searches from one position, as [absolute row, column], up to another one.
      def initialize(screen, from, to)
        @screen = screen
        @from = from
        @to = to
      end

      # The position of the last place where +text+ is, or nil. Its first line can
      # stand after a prompt. The shell can indent the others.
      def find(text)
        first, *others = text.strip.split("\n").map { |line| line.strip.b }
        return unless first

        texts = printed_lines
        starts = texts.map { |_, line| line.lstrip }
        (texts.size - others.size - 1).downto(0) do |index|
          next unless others.each.with_index(index + 1).all? { |line, below| starts[below].start_with?(line) }

          row, line = texts[index]
          offset = last_place(line, first)
          position = position_at(row, offset) if offset
          return position if position
        end
        nil
      end

      private

      # The first row and the bytes of every line. Rows that only wrapped are one.
      def printed_lines
        continued = false
        first_row = [@from[0], @to[0] - ROW_LIMIT + 1].max
        (first_row..@to[0]).each_with_object([]) do |row, lines|
          line, first, count = cells(row)
          next continued = false unless line

          text = line.text(first, count).b
          continued ? lines.last[1] << text : lines << [row, text]
          continued = line.wrapped
        end
      end

      # The line of a row, and the first and the number of its cells to search.
      def cells(row)
        line = @screen.line_at(row) or return
        first = row == @from[0] ? @from[1] : 0
        stop = row == @to[0] ? @to[1] : line.size
        stop = line.size - 1 if line.gap? && stop == line.size
        [line, first, [stop - first, 0].max]
      end

      # In bytes. A command ends with its line or before a blank: the same letters
      # inside a word are those of a prompt at the right.
      def last_place(line, text)
        offset = line.bytesize
        while offset && !offset.negative?
          offset = line.byterindex(text, offset) or return
          return offset if [nil, BLANK].include?(line.getbyte(offset + text.bytesize))

          offset -= 1
        end
      end

      # The cell at an offset in bytes from the start of a row, or nil when that is
      # inside a cell.
      def position_at(row, offset)
        line, x, count = cells(row)
        while offset >= (size = line.text(x, count).bytesize)
          offset -= size
          line, x, count = cells(row += 1)
        end
        while offset.positive? || line.spacer?(x)
          offset -= line.text(x, 1).bytesize
          x += 1
        end
        [row, x] if offset.zero?
      end
    end
  end
end
