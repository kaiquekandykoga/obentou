# frozen_string_literal: true

module Obentou
  class Screen
    # A few bytes can ask for some screens full of the same cells, thousands of
    # times. So rows that are all alike are copies of one.
    module Repetition
      # Writes a character many times. The first and the last row can be full only in
      # part, and the last one leaves behind what #rewrite needs.
      def repeat(char, width, count, style, insert: false)
        in_row = @cols / width
        first = (@cols - next_x) / width
        full = @autowrap && in_row.positive? ? (count - first - 1) / in_row : 0
        if full.positive?
          write_cells(cells_of(char, width, first), style, insert) if first.positive?
          write_rows(cells_of(char, width, in_row), full, style, insert)
          count -= first + (full * in_row)
        end
        return write([char] * count, style, insert:) if width == 1

        while count.positive?
          fitting = [count, (@cols - next_x) / width].min
          if fitting > 1 then write_cells(cells_of(char, width, fitting), style, insert)
          else put(char, width, style, insert:)
          end
          count -= [fitting, 1].max
        end
      end

      private

      # Returns as many lines that are full of one character. A program can ask for
      # the same again and again, so those that are still like that stay.
      def renew_lines(lines, char, style)
        row = @full_row = full_row(char, style)
        lines.map { |line| line.renew(row) }
      end

      # The last one if it is the same. Two equal styles can differ only when they are
      # like the default one (see Line#length), and then they have no background.
      def full_row(char, style)
        if @full_row&.size == @cols && @full_row.chars[0] == char
          known = @full_row.styles[0]
          return @full_row if known.equal?(style) || (style.bg && known == style)
        end
        return Line.new(@cols, style) if char == Line::BLANK

        Line.from([char] * @cols, [style] * @cols)
      end

      def cells_of(char, width, count) = (width == 2 ? [char, Line::SPACER] : [char]) * count

      # Writes cells into the rest of a row, where they fit.
      def write_cells(cells, style, insert)
        count = cells.size
        cut_images(@x, count) unless @placements.empty?
        line = @lines[@y]
        line.insert(@x, count, style.erased) if insert
        line.write(@x, cells, style)
        advance(count)
      end

      # Writes the same cells into each of the next +count+ rows. They fill them, apart
      # from a last column that is too narrow for a wide character.
      def write_rows(cells, count, style, insert)
        while count.positive?
          return scroll_rows(cells, count, style) if @y == @bottom

          wrap(style, gap: gap_at_end?)
          write_cells(cells, style, insert)
          count -= 1
        end
      end

      # Does the same at the lower margin, where each of the rows is a new line.
      def scroll_rows(cells, count, style)
        row = Line.new(@cols, style.erased)
        row.write(0, cells, style)
        while count.positive?
          scrolled = [count, @bottom - @top + 1].min
          last = @lines[@bottom]
          gap = gap_at_end?
          scroll_up(scrolled, style, blank: row.dup)
          last.wrap(gap:)
          first = @bottom - scrolled + 1
          (first...@bottom).each { |index| @lines[index].wrap(gap: cells.size < @cols) }
          (first..@bottom).each { |index| cut_images(0, cells.size, index) } unless @placements.empty?
          move_after(cells.size)
          count -= scrolled
        end
      end
    end
  end
end
