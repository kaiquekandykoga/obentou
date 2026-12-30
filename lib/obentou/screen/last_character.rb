# frozen_string_literal: true

module Obentou
  class Screen
    # Changes the last character written, when more codepoints arrive for it.
    module LastCharacter
      # Writes the last character again, after more codepoints have joined it.
      # Only valid as long as nothing else has changed the screen. A character
      # can become wide, but never narrow.
      def rewrite(char, width, style, insert: false)
        return unless @last_x # It did not fit.

        line = @lines[@y]
        return line.put(@last_x, char, width, style) if width == 1 || line.spacer?(@last_x + 1)

        @x = @last_x
        @at_end = false
        if @x == row_end - 1 then restore_edge(line)
        elsif insert && between_side_margins? then line.delete(@x, 1, style.erased, row_end)
        end
        put(char, width, style, insert:)
      end

      # Adds a combining mark to the character before the cursor. As in xterm, the
      # first column of a row has one too: its own.
      def combine(mark)
        @combined_x = nil
        x = @at_end ? @x : [@x - 1, row_start].max
        x -= 1 if x.positive? && @lines[@y].spacer?(x)
        @combined_x = x
        @combined_char = @lines[@y].chars[x]
        @lines[@y].combine(x, mark)
      end

      # Takes back the last #combine: its mark belongs to the next character.
      # Only valid as long as nothing else has changed the screen.
      def uncombine
        line = @lines[@y]
        line.restore(@combined_x, @combined_char, line.styles[@combined_x]) if @combined_x
      end

      private

      # A narrow character is about to be written into the last column of a row, after
      # +count+ - 1 others. More codepoints can make it wide, and then it moves to
      # the next row, or is lost, and leaves behind what was there before.
      def remember_edge(line, count, insert)
        last = @x + count - 1
        from = insert ? @x : last
        @edge_char = line.chars[from]
        @edge_style = line.styles[from]
        @edge_wide = nil
        @edge_end = @at_end
        @edge_gap = line.gap?
        if @edge_char == Line::SPACER && count == 1 then @edge_wide = line.chars[from - 1]
        elsif @edge_char == Line::SPACER || line.spacer?(from + 1) then @edge_char = Line::BLANK
        end
        @edge_placements = @placements.empty? ? nil : placements_at_edge(count)
      end

      # The images before the last column is written, if that cuts one of them.
      def placements_at_edge(count)
        cut_images(@x, count - 1)
        @placements.dup if image_to_cut?(@base + @y, @x + count - 1, 1)
      end

      def restore_edge(line)
        last = @x
        @at_end = @edge_end
        line.restore(last - 1, @edge_wide, line.styles[last - 1]) if @edge_wide
        line.restore(last, @edge_char, @edge_style, gap: @edge_gap)
        return unless @edge_placements

        @placements = @edge_placements
        forget_images
      end
    end
  end
end
