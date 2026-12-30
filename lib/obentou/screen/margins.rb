# frozen_string_literal: true

module Obentou
  class Screen
    # The part of the screen that scrolls. The upper and the lower margin limit its
    # rows, and the side margins its columns, when they are not those of the screen.
    #
    # Rows that scroll between side margins stay the same lines, and only their
    # cells move. So nothing gets into the history, and what belongs to whole rows,
    # such as commands, stays.
    module Margins
      attr_reader :top, :bottom, :left, :right

      def set_region(top, bottom)
        @top = top
        @bottom = bottom
      end

      # A wrap can only be pending at the end of a row.
      def set_side_margins(left, right)
        @left = left
        @right = right
        @margins = left.positive? || right < @cols - 1
        @at_end &&= @x == row_end - 1
      end

      def reset_side_margins = set_side_margins(0, @cols - 1)

      def reset_margins
        set_region(0, @rows - 1)
        reset_side_margins
      end

      # The column after the last one that the cursor can reach. As in xterm, the
      # right margin only stops what does not begin after it.
      def row_end = @x > @right ? @cols : @right + 1

      # Whether the rows that leave the region go to the history, and do not get lost.
      def scrolls_into_history? = @top.zero? && !@margins

      private

      def row_start = @x < @left ? 0 : @left
      # Insert mode moves cells only between the side margins. So it begins to do so
      # where the text gets there, also when that is in the middle of it.
      def shifting_end = @x < @left ? @left : row_end

      def between_side_margins? = !@margins || @x.between?(@left, @right)
      def between_margins? = @y.between?(@top, @bottom) && between_side_margins?

      # Does the same as Screen#write, which runs for every text and must not become
      # slower for a feature that few programs use.
      def write_between_margins(codes, style, insert)
        until codes.empty?
          wrap(style) if pending_wrap
          edge = row_end
          count = [codes.size, (insert ? shifting_end : edge) - @x].min
          line = @lines[@y]
          shifts = insert && between_side_margins?
          remember_edge(line, count, shifts) if @x + count == edge && count == codes.size
          cut_images(@x, count) unless @placements.empty?
          line.insert(@x, count, style.erased, edge) if shifts
          line.write(@x, codes.first(count), style)
          @last_x = @x + count - 1
          advance_to(@x + count, edge)
          rest = codes.drop(count)
          return replace_last(codes, style, shifts) if @at_end && !@autowrap && rest.any?

          codes = rest
        end
      end

      def put_between_margins(char, width, style, insert)
        wrap(style) if pending_wrap
        if @x + width > row_end
          return @last_x = nil unless room_at_end?(width, row_end)

          @autowrap ? wrap(style) : @x = row_end - width
        end
        edge = row_end
        line = @lines[@y]
        insert &&= between_side_margins?
        remember_edge(line, 1, insert) if width == 1 && @x == edge - 1
        cut_images(@x, width) unless @placements.empty?
        line.insert(@x, width, style.erased, edge) if insert
        line.put(@x, char, width, style)
        @last_x = @x
        advance_to(@x + width, edge)
      end

      # Like Screen#advance, in a row that ends before the column +edge+.
      def advance_to(x, edge)
        @x = [x, edge - 1].min
        return if x < edge

        @lines[@y].fill_gap if edge == @cols
        @at_end = true
      end

      # Moves the cells in the rows from +from+ to the lower margin up by +count+
      # rows, or down when it is negative.
      def scroll_cells(from, count, style)
        lines = @lines[from..@bottom]
        size = lines.size
        count = count.clamp(-size, size)
        return if count.zero?

        move_placements(from, -count)
        unwrap_above(from)
        width = @right - @left + 1
        lines.each { |line| line.separate(@left, width) }
        order = count.positive? ? (0...size) : (size - 1).downto(0)
        order.each do |index|
          source = index + count
          if source.between?(0, size - 1) then lines[index].take_cells(lines[source], @left, width)
          else lines[index].erase(@left, width, style)
          end
        end
      end

      # Whether an image moves together with the cells that scroll.
      def scrolls_with_cells?(placement)
        !@margins || (placement.col >= @left && placement.col + placement.cols <= @right + 1)
      end
    end
  end
end
