# frozen_string_literal: true

module Obentou
  module Input
    # A part of the screen that is a small screen of its own: the pane of a terminal
    # multiplexer, or the whole screen. Its lines have only its own cells, and columns
    # are counted from its left side. It keeps its place when the text scrolls.
    #
    # The program that draws it cannot say that a line goes on in the next row. So a
    # row that is filled up to its last cell does, if there is something in the first
    # cell of the next one.
    class Pane
      # Lines and blocks of a drawn box are no text.
      DRAWN = 0x2500..0x259F

      # +left+ and +top+ are visible cells.
      attr_reader :left, :top, :rows

      def self.whole(screen) = new(screen, left: 0, top: 0, cols: screen.cols, rows: screen.rows)

      def initialize(screen, left:, top:, cols:, rows:)
        @screen = screen
        @left = left
        @top = top
        @width = cols
        @rows = rows
      end

      # The window can become smaller.
      def cols = @width.clamp(1, [@screen.cols - @left, 1].max)

      # The absolute row at its top.
      def viewport_top = @screen.viewport_top + @top

      def cover?(x, y) = x.between?(@left, @left + @width - 1) && y.between?(@top, @top + @rows - 1)

      # The part of a line that is in the pane, or nil. +row+ is absolute.
      def line_at(row)
        line = whole_line(row) or return
        return line if whole_width? && line.wrapped

        goes_on = filled?(line, @left + cols - 1) && whole_line(row + 1)&.then { |below| filled?(below, @left) }
        return line if whole_width? && !goes_on

        part = Line.from(line.chars[@left, cols] || [], line.styles[@left, cols] || [])
        part.wrap if goes_on
        part
      end

      private

      def whole_width? = @left.zero? && @width >= @screen.cols

      def whole_line(row)
        @screen.line_at(row) if row.between?(viewport_top, viewport_top + @rows - 1)
      end

      def filled?(line, column)
        char = line.chars[column]
        !char.nil? && char != Line::BLANK && !(char.is_a?(Integer) && DRAWN.cover?(char))
      end
    end
  end
end
