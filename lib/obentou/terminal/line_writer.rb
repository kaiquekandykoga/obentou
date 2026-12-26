# frozen_string_literal: true

module Obentou
  class Terminal
    # Writes lines of cells as text that a terminal of any width can show.
    class LineWriter
      # The sequence that makes a style, and its link or nil.
      Look = Data.define(:sgr, :link)
      PLAIN = Look.new(sgr: "\e[0m", link: nil)
      LINE_BREAK = "\r\n"
      private_constant :Look, :PLAIN, :LINE_BREAK

      def initialize(lines)
        @lines = lines
        @joined = find_joined
        @text = +""
        @cells = [] # Those that all have the current look, and are not written yet.
        @look = PLAIN
        @looks = {}.compare_by_identity
      end

      # Every line of the +range+ ends with a break, unless it goes on in the next one.
      def write(range)
        @text = +""
        range.each do |index|
          line = @lines[index]
          next add_cells(line, joined_size(line, @lines[index + 1])) if @joined[index]

          add_cells(line, line.length)
          finish_look
          @text << LINE_BREAK
        end
        finish_look
        @text
      end

      private

      # Whether each line goes on in the next one, and some text is still to come.
      # Shells erase the row after a full one, and without text nothing would show
      # that there was a row: so an empty one becomes a line of its own.
      def find_joined
        joined = Array.new(@lines.size, false)
        (@lines.size - 2).downto(0) do |index|
          joined[index] = @lines[index].wrapped && (joined[index + 1] || !@lines[index + 1].empty?)
        end
        joined
      end

      # A wide character makes its gap again if it still has to. If a program has
      # replaced it, the gap is a blank.
      def joined_size(line, after) = line.gap? && after.spacer?(1) ? line.size - 1 : line.size

      # Neighbours mostly share their style.
      def add_cells(line, count)
        styles = line.styles
        x = 0
        while x < count
          style = styles[x]
          from = x
          x += 1
          x += 1 while x < count && style.equal?(styles[x])
          change_look(@looks[style] ||= look_of(style))
          @cells.concat(line.chars[from, x - from])
        end
      end

      def look_of(style)
        link = style.link unless style.link&.match?(/\p{Cc}/)
        Look.new(sgr: "\e[#{Sgr.describe(style)}m", link:)
      end

      def change_look(look)
        return if look.equal?(@look) || look == @look

        write_cells
        @text << look.sgr if look.sgr != @look.sgr
        @text << "\e]8;;#{look.link}\e\\" if look.link != @look.link
        @look = look
      end

      def finish_look
        write_cells
        change_look(PLAIN)
      end

      def write_cells
        return if @cells.empty?

        text = @cells.pack("U*") if @cells.none?(String)
        @text << (text && Width.simple?(text) && !@cells.include?(Line::SPACER) ? text : complex_text)
        @cells.clear
      end

      # Programs can put characters next to each other that would join when they are
      # written at once. A sequence between them prevents that.
      def complex_text
        cells = cells_with_width
        text = cells.map(&:first).join
        return text if Width.simple?(text) || shown_cells(text) == cells

        cells.map { |cell, width| separated(cell, width) }.join(@look.sgr)
      end

      def cells_with_width
        @cells.filter_map.with_index do |char, index|
          next if char == Line::SPACER

          [char.is_a?(String) ? char : char.chr(Encoding::UTF_8), @cells[index + 1] == Line::SPACER ? 2 : 1]
        end
      end

      # The cells that a terminal makes of the text.
      def shown_cells(text)
        cells = []
        Width.each_cluster(text) do |cluster|
          width = Width.of(cluster)
          width.zero? && cells.any? ? cells.last[0] += cluster : cells << [cluster, width]
        end
        cells
      end

      # A mark that came later has not changed the width, but would do so now.
      def separated(cell, width)
        return cell if shown_cells(cell) == [[cell, width]]

        size = (cell.length - 1).downto(1).find { |count| shown_cells(cell[0, count]) == [[cell[0, count], width]] }
        size ? "#{cell[0, size]}#{@look.sgr}#{cell[size..]}" : cell
      end
    end
  end
end
