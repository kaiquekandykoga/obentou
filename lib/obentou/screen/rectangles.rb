# frozen_string_literal: true

module Obentou
  class Screen
    # Changes the cells in a range of columns and a range of rows. The cursor stays,
    # and so does a wrap that is pending there.
    module Rectangles
      def fill_rectangle(columns, rows, code, style)
        codes = [code] * columns.size
        change_rectangle(columns, rows) { |line| line.write(columns.begin, codes, style) }
      end

      # Protected cells stay when this is +selective+.
      def erase_rectangle(columns, rows, style, selective: false)
        if selective then rows.each { |row| erase_unprotected(row, columns.begin, columns.end, style, above: false) }
        else change_rectangle(columns, rows) { |line| line.erase(columns.begin, columns.size, style) }
        end
      end

      # Copies the cells to the column +x+ and the row +y+, where they have to fit.
      def copy_rectangle(columns, rows, x, y)
        cells = @lines[rows].map { |line| line.cells(columns.begin, columns.size) }
        change_rectangle(x...(x + columns.size), y...(y + rows.size)) { |line| line.paste(x, *cells.shift) }
      end

      private

      # A row whose end is replaced does not continue in the next one.
      def change_rectangle(columns, rows)
        rows.each do |row|
          cut_images(columns.begin, columns.size, row) unless @placements.empty?
          yield @lines[row]
          @lines[row].unwrap if columns.include?(@cols - 1)
        end
      end
    end
  end
end
