# frozen_string_literal: true

module Obentou
  module Input
    # Finds the panes that a program such as tmux divides the screen into, by the
    # lines between them. So it works for every multiplexer, and on other computers.
    #
    # Tables and trees have such lines too. Those of panes go from one end of the
    # screen to the other, or to another line that does. A status line can be there.
    class Panes
      UP = 1
      DOWN = 2
      LEFT = 4
      RIGHT = 8
      ACROSS = LEFT | RIGHT
      ALONG = UP | DOWN

      # In which directions the lines go from the middle of a character.
      ARMS = {
        [0x2502, 0x2503, 0x2551] => ALONG, [0x2500, 0x2501, 0x2550] => ACROSS,
        [*0x251C..0x2523, *0x255E..0x2560] => ALONG | RIGHT, [*0x2524..0x252B, *0x2561..0x2563] => ALONG | LEFT,
        [*0x252C..0x2533, *0x2564..0x2566] => ACROSS | DOWN, [*0x2534..0x253B, *0x2567..0x2569] => ACROSS | UP,
        [*0x253C..0x254B, *0x256A..0x256C] => ACROSS | ALONG
      }.flat_map { |codes, arms| codes.map { |code| [code, arms] } }.to_h.freeze
      # Only what a program draws inside of a pane has them.
      CORNERS = [*0x250C..0x251B, *0x2552..0x255D, *0x256D..0x2570].to_h { |code| [code, true] }.freeze
      # tmux can show the active pane with them.
      ARROWS = 0x2190..0x2193
      DRAWN = 0x2500..0x2570
      MIN_ROWS = 3

      # A vertical line. The rows are visible ones.
      Border = Data.define(:column, :top, :bottom)
      # The cells of a row between two borders. +crossed+ says that a horizontal
      # border fills them.
      Span = Data.define(:left, :right, :crossed)
      private_constant :Border, :Span

      # The panes on the screen of +terminal+, or nil: the primary one has none.
      def self.of(terminal) = (new(terminal.screen) if terminal.alternate?)

      def initialize(screen)
        @screen = screen
        @rows = Array.new(screen.rows) { |y| screen.line_at(screen.viewport_top + y).chars }
        @last_row = @rows.size - 1
        @last_column = screen.cols - 1
      end

      # The pane around a visible cell, or nil. It has a vertical border at one side at
      # least: horizontal lines alone are drawn by many programs in their own text.
      def at(x, y)
        area = area(x, y)
        area if area.cols < @screen.cols && !@crossed.include?(area)
      end

      # The one of +all+ around a visible cell, or the whole screen for a border.
      def area(x, y) = all.find { |pane| pane.cover?(x, y) } || Pane.whole(@screen)

      # The panes, and the rows without any, that have every cell outside of vertical borders once.
      def all = @all ||= find

      private

      def find
        @crossed = []
        panes = []
        open = {} # The spans that can go on in the next row, and where they began.
        (0..@last_row).each do |y|
          spans = spans(y)
          (open.keys - spans).each { |span| panes << pane(span, open.delete(span), y - 1) }
          spans.each { |span| span.crossed ? panes << pane(span, y, y) : open[span] ||= y }
        end
        open.each { |span, top| panes << pane(span, top, @last_row) }
        panes
      end

      def pane(span, top, bottom)
        pane = Pane.new(@screen, left: span.left, top:, cols: span.right - span.left + 1, rows: bottom - top + 1)
        @crossed << pane if span.crossed
        pane
      end

      def spans(y)
        columns = borders.filter_map { |border| border.column if y.between?(border.top, border.bottom) }
        return [Span.new(0, @last_column, false)] if columns.empty?

        [nil, *columns, nil].each_cons(2).filter_map do |before, after|
          left = before ? before + 1 : 0
          right = after ? after - 1 : @last_column
          crossed = (before && arms(before, y).anybits?(RIGHT)) || (after && arms(after, y).anybits?(LEFT)) || false
          Span.new(left, right, crossed) if left <= right
        end
      end

      # From the left to the right.
      def borders = @borders ||= columns.flat_map { |x| lines_in(x) }.select { |line| border?(line) }

      # Those with a vertical line in them.
      def columns
        @rows.flat_map do |chars|
          chars.each_index.select { |x| DRAWN === chars[x] && ARMS.fetch(chars[x], 0).anybits?(ALONG) }
        end.uniq.sort
      end

      def lines_in(x)
        arms = @rows.each_index.map { |y| arms_or_arrow(x, y) }
        rows = @rows.each_index.slice_when { |y, below| !(arms[y].anybits?(DOWN) && arms[below].anybits?(UP)) }
        rows.map { |part| Border.new(x, part.first, part.last) }
      end

      def border?(line)
        return false if line.bottom - line.top + 1 < [MIN_ROWS, @rows.size].min

        ends?(line.column, line.top, UP) && ends?(line.column, line.bottom, DOWN) &&
          (line.top..line.bottom).all? { |y| crossed_by_borders?(line.column, y) }
      end

      # Whether a line can end here: at a horizontal border, or at an end of the
      # screen, with a row for a status line.
      def ends?(x, y, direction)
        arms = arms(x, y)
        return !arms.anybits?(direction) if arms.anybits?(ACROSS)

        last, beyond = direction == UP ? [0, y - 1] : [@last_row, y + 1]
        return true if y == last
        return false if CORNERS.key?(@rows[beyond][x])

        arms(x, beyond).anybits?(ACROSS) ? crossed_by_borders?(x, beyond) : beyond == last
      end

      def crossed_by_borders?(x, y)
        arms = arms(x, y)
        return true unless arms.anybits?(ACROSS)

        from_left, from_right = (@horizontal ||= {})[y] ||= [lines_from(y, LEFT), lines_from(y, RIGHT)]
        (!arms.anybits?(LEFT) || from_left[x]) && (!arms.anybits?(RIGHT) || from_right[x])
      end

      # Whether each cell of a row has a horizontal line on that side that comes from the
      # end of the screen or from a vertical one. There can be a title in it.
      def lines_from(y, side)
        other = ACROSS & ~side
        order = side == LEFT ? 0..@last_column : @last_column.downto(0)
        found = line_or_title?(order.first, y)
        order.each_with_object([]) do |x, cells|
          cells[x] = found
          arms = arms(x, y)
          if CORNERS.key?(@rows[y][x]) then found = false
          elsif arms.anybits?(ALONG) && (arms & ACROSS) != ACROSS then found = arms.anybits?(other)
          end
        end
      end

      # At an end of the screen. A border is there, or a title that hides it.
      def line_or_title?(x, y)
        char = @rows[y][x]
        DRAWN === char ? arms(x, y).anybits?(ACROSS) : char != Line::BLANK
      end

      def arms(x, y) = ARMS.fetch(@rows[y][x], 0)

      # An arrow is a part of the line that it interrupts.
      def arms_or_arrow(x, y)
        return arms(x, y) unless ARROWS === @rows[y][x] && y.between?(1, @last_row - 1)

        arms(x, y - 1).anybits?(DOWN) && arms(x, y + 1).anybits?(UP) ? ALONG : 0
      end
    end
  end
end
