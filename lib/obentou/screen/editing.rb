# frozen_string_literal: true

module Obentou
  class Screen
    # Inserts, deletes and erases cells around the cursor.
    module Editing
      # Like in xterm, these cancel a pending wrap. A row whose end is blank now
      # does not continue in the next one.
      def insert_chars(count, style)
        @at_end = false
        count = count.clamp(0, @cols - @x)
        @lines[@y].insert(@x, count, style)
        @lines[@y].unwrap if @x + count == @cols
      end

      def delete_chars(count, style)
        @at_end = false
        @lines[@y].delete(@x, count.clamp(0, @cols - @x), style)
        @lines[@y].unwrap
      end

      def erase_chars(count, style)
        @at_end = false
        count = count.clamp(0, @cols - @x)
        cut_images(@x, count) unless @placements.empty?
        @lines[@y].erase(@x, count, style)
        @lines[@y].unwrap if @x + count == @cols
      end

      # +mode+: 0 erases after the cursor, 1 before it, 2 everything. Protected
      # cells stay when this is +selective+.
      def erase_line(mode, style, selective: false)
        from = mode.zero? ? @x : 0
        to = mode == 1 ? @x : @cols - 1
        if selective && protected_cells?(@y, from, to)
          erase_unprotected(@y, from, to, style, above: !mode.zero?)
          return @at_end = false
        end
        cut_images(from, to - from + 1) unless @placements.empty?
        @lines[@y].erase(from, to - from + 1, style)
        erase_commands(@y, @y) if @last_command && from.zero? && to == @cols - 1
        if to == @cols - 1
          @lines[@y].unwrap
          # Shells erase after the cursor while they print a long command, right
          # after it wrapped, so that keeps the rows joined.
          unwrap_above(@y) if from.zero? && !mode.zero?
        end
        @at_end = false
      end

      def erase_display(mode, style, selective: false)
        rows = case mode # The row of the cursor counts when nothing of it is left.
               when 0 then (@x.zero? ? @y : @y + 1)...@rows
               when 1 then 0...(@x == @cols - 1 ? @y + 1 : @y)
               else 0...@rows
               end
        mode == 2 ? @at_end = false : erase_line(mode, style, selective:)
        return if rows.none?

        kitty = mode.positive? || rows.size == @rows
        return erase_rows(rows, style, kitty:) unless selective

        rows.chunk { |row| protected_cells?(row, 0, @cols - 1) }.each do |kept, block|
          if kept then block.each { |row| erase_unprotected(row, 0, @cols - 1, style) }
          else erase_rows(block.first..block.last, style, kitty:)
          end
        end
      end

      # The alignment test (DECALN) shows the letter E everywhere.
      def fill(code)
        @lines.each do |line|
          line.write(0, [code] * @cols, Style::DEFAULT)
          line.unwrap
        end
        unwrap_above(0)
        erase_commands(0, @rows - 1) if @last_command
        erase_images(0...@rows, kitty: false)
        set_region(0, @rows - 1)
        move_to(0, 0)
      end

      # Moves the line of the cursor, with all rows it wraps over, to the top and
      # forgets everything else.
      def clear_above_cursor
        rows = wrapped_rows(@y)
        kept = @lines[rows]
        kept.last.unwrap
        @lines = kept + Array.new(@rows - kept.size) { Line.new(@cols) }
        @y -= rows.begin
        keep_command(rows)
        x, y = @saved_position
        @saved_position = [x, [y - rows.begin, 0].max]
        @placements.clear
        clear_history
      end

      private

      def erase_rows(rows, style, kitty:)
        rows.each do |row|
          @lines[row].erase(0, @cols, style)
          @lines[row].unwrap
        end
        erase_commands(rows.min, rows.max) if @last_command
        unwrap_above(rows.begin)
        erase_images(rows, kitty:)
      end

      def protected_cells?(row, from, to) = (from..to).any? { |x| @lines[row].protected?(x) }

      # Erases the cells around the protected ones. Rows stay joined where a full
      # erase would separate them, as long as the text there is protected.
      def erase_unprotected(row, from, to, style, above: true)
        line = @lines[row]
        (from..to).chunk { |x| line.protected?(x) }.each do |kept, cells|
          next if kept

          cut_images(cells.first, cells.size, row) unless @placements.empty?
          line.erase(cells.first, cells.size, style)
        end
        return if to < @cols - 1

        line.unwrap unless line.end_protected?
        unwrap_above(row) if above && from.zero? && !line.protected?(0)
      end

      # The rows on the screen that show the same line as +row+.
      def wrapped_rows(row)
        first = last = row
        first -= 1 while first.positive? && @lines[first - 1].wrapped
        last += 1 while last < @rows - 1 && @lines[last].wrapped
        first..last
      end
    end
  end
end
