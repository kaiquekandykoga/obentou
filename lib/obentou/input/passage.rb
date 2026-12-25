# frozen_string_literal: true

module Obentou
  module Input
    # The text of the rows that one line of a program fills, and the cells that
    # it came from. Offsets into the text are in bytes.
    class Passage
      # A line can fill the whole history. It is cut where the number of a row
      # is a multiple of this, so that every row is always in the same passage.
      ROWS = 64
      # The rows after a cut that are in the text too, for what goes on there.
      OVERLAP = 8

      # +first+ and +last+ are absolute rows, and +size+ is their part of the text.
      attr_reader :text, :first, :last, :size

      # Returns nil when there is no such row.
      def self.at(screen, row)
        return unless screen.line_at(row)

        first = row
        first -= 1 until (first % ROWS).zero? || !screen.line_at(first - 1)&.wrapped
        lines = [screen.line_at(first)]
        limit = ROWS - (first % ROWS)
        while lines.size < limit + OVERLAP && lines.last.wrapped && (line = screen.line_at(first + lines.size))
          lines << line
        end
        new(first, lines, [lines.size, limit].min)
      end

      def initialize(first, lines, count)
        @first = first
        @last = first + count - 1
        @lines = lines
        @starts = [0]
        @text = +""
        lines.each do |line|
          @text << text_of(line)
          @starts << @text.bytesize
        end
        @size = @starts[count]
        @columns = {}
      end

      def part(from, to) = @text.byteslice(from, to - from)

      # Yields where the matches of a pattern begin and end, but not the empty
      # ones. Raises Regexp::TimeoutError when they take longer than +limit+.
      def each_match(pattern, limit: nil)
        deadline = nil
        @text.scan(pattern) do
          from, to = Regexp.last_match.byteoffset(0)
          break if from >= @size

          yield from, to if to > from
          raise Regexp::TimeoutError if limit && now > (deadline ||= now + limit)
        end
      end

      # Yields where the hyperlinks of programs begin and end, and their address.
      def each_link
        ranges = link_cells.slice_when { |before, cell| before[2] != cell[2] || before[1] != cell[0] }
        ranges.each { |cells| yield cells.first[0], cells.last[1], cells.first[2] if cells.first[0] < @size }
      end

      # The part of the text that the rows between two absolute ones have.
      def offsets(from, to) = @starts[from - @first]...@starts[[to - @first + 1, @lines.size].min]

      # The row and the column of the character at +offset+.
      def position(offset)
        index = row_index(offset)
        [@first + index, columns(index, offset)[0]]
      end

      # The cells of a part of the text as [row, column, count], one for each row.
      def cells(from, to)
        index = row_index(from)
        return [[@first + index, *extent(index, from, to - 1)]] if to <= @starts[index + 1]

        (index..row_index(to - 1)).filter_map do |index|
          first = [from, @starts[index]].max
          last = [to, @starts[index + 1]].min - 1
          [@first + index, *extent(index, first, last)] if last >= first # A row can have no text.
        end
      end

      private

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      def bytes_of(char) = char.is_a?(String) ? char.bytesize : char.chr(Encoding::UTF_8).bytesize

      # Where the text of every cell with a hyperlink begins and ends, and the address.
      def link_cells
        @lines.each_with_index.with_object([]) do |(line, index), cells|
          next if line.styles.none?(&:link)

          to = @starts[index]
          line.chars.each_with_index do |char, column|
            next if char == Line::SPACER || to >= @starts[index + 1]

            from = to
            to += bytes_of(char)
            link = line.styles[column].link
            cells << [from, to, link] if link
          end
        end
      end

      # The blanks after the end of a line are no text.
      def text_of(line)
        return line.text.rstrip unless line.wrapped

        line.text(0, line.gap? ? line.size - 1 : line.size)
      end

      # The last row that begins at +offset+ or before it.
      def row_index(offset) = (@starts.bsearch_index { |start| start > offset } || @starts.size) - 1

      # The column and the number of the cells between two offsets of a row.
      def extent(index, first, last)
        return [first - @starts[index], last - first + 1] unless columns_of(index)

        column = columns(index, first)[0]
        [column, columns(index, last)[1] - column + 1]
      end

      # The first and the last column of the character at +offset+.
      def columns(index, offset)
        offset -= @starts[index]
        ranges = columns_of(index)
        ranges ? ranges[offset] : [offset, offset]
      end

      # The columns of every byte of a row, or nil when each byte has its own.
      def columns_of(index)
        return @columns[index] if @columns.key?(index)

        @columns[index] = wide_columns(index)
      end

      def wide_columns(index)
        chars = @lines[index].chars
        length = @starts[index + 1] - @starts[index]
        return if chars.first(length).all? { |char| char.is_a?(Integer) && char.between?(1, 127) }

        chars.each_with_index.with_object([]) do |(char, column), ranges|
          next if char == Line::SPACER

          last = chars[column + 1] == Line::SPACER ? column + 1 : column
          bytes_of(char).times { ranges << [column, last] }
        end
      end
    end
  end
end
