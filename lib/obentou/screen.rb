# frozen_string_literal: true

module Obentou
  # The grid of cells, its cursor, its scrollback history and the images on it.
  class Screen
    attr_reader :cols, :rows, :lines, :history, :x, :y, :top, :bottom, :placements, :scroll_offset, :base,
                :pending_wrap
    attr_accessor :autowrap, :history_limit

    # +base+ is the absolute number of the first line of the grid. It grows
    # with every line that scrolls off the top.
    def initialize(cols:, rows:, history_limit: 0)
      @cols = cols
      @rows = rows
      @history_limit = history_limit
      @history = []
      @lines = Array.new(rows) { Line.new(cols) }
      @placements = []
      @x = @y = @base = @scroll_offset = 0
      @autowrap = true
      @pending_wrap = false
      set_region(0, rows - 1)
    end

    # -- Text --------------------------------------------------------------

    # Writes codepoints that are one cell wide each.
    def write(codes, style, insert: false)
      total = codes.size
      offset = 0
      while offset < total
        wrap if @pending_wrap
        count = [total - offset, @cols - @x].min
        line = @lines[@y]
        line.insert(@x, count, style.erased) if insert
        line.write(@x, count == total ? codes : codes[offset, count], style)
        offset += count
        advance(count)
        return line.write(@cols - 1, [codes.last], style) if offset < total && !@autowrap
      end
    end

    # Writes one character that can be wide or made of several codepoints.
    def put(char, width, style, insert: false)
      wrap if @pending_wrap
      if @x + width > @cols
        return if width > @cols

        @autowrap ? wrap : @x = @cols - width
      end
      line = @lines[@y]
      line.insert(@x, width, style.erased) if insert
      line.put(@x, char, width, style)
      advance(width)
    end

    # Adds a combining mark to the last character written.
    def combine(mark)
      x = @pending_wrap ? @x : @x - 1
      return if x.negative?

      x -= 1 if x.positive? && @lines[@y].spacer?(x)
      @lines[@y].combine(x, mark)
    end

    # -- Cursor ------------------------------------------------------------

    def move_to(x, y)
      @x = x.clamp(0, @cols - 1)
      @y = y.clamp(0, @rows - 1)
      @pending_wrap = false
    end

    # Vertical movement stops at the scroll region when it starts inside.
    def move_by(dx, dy)
      low = @y >= @top ? @top : 0
      high = @y <= @bottom ? @bottom : @rows - 1
      move_to(@x + dx, (@y + dy).clamp(low, high))
    end

    def carriage_return = move_to(0, @y)

    def linefeed(style = Style::DEFAULT)
      @pending_wrap = false
      if @y == @bottom then scroll_up(1, style)
      elsif @y < @rows - 1 then @y += 1
      end
    end

    def reverse_linefeed(style = Style::DEFAULT)
      @pending_wrap = false
      if @y == @top then scroll_down(1, style)
      elsif @y.positive? then @y -= 1
      end
    end

    # -- Scrolling ---------------------------------------------------------

    def set_region(top, bottom)
      @top = top
      @bottom = bottom
    end

    def scroll_up(count, style, from: @top)
      count = count.clamp(0, @bottom - from + 1)
      from.zero? ? scroll_into_history(count) : move_placements(from, -count)
      count.times do
        line = @lines.delete_at(from)
        push_history(line) if from.zero?
        @lines.insert(@bottom, Line.new(@cols, style))
      end
      drop_old_placements if from.zero?
    end

    def scroll_down(count, style, from: @top)
      count = count.clamp(0, @bottom - from + 1)
      move_placements(from, count)
      count.times do
        @lines.delete_at(@bottom)
        @lines.insert(from, Line.new(@cols, style))
      end
    end

    def insert_lines(count, style)
      return unless @y.between?(@top, @bottom)

      scroll_down(count, style, from: @y)
      carriage_return
    end

    def delete_lines(count, style)
      return unless @y.between?(@top, @bottom)

      # Deleting at the first row is an edit: nothing goes to the history.
      count = count.clamp(0, @bottom - @y + 1)
      move_placements(@y, -count)
      count.times do
        @lines.delete_at(@y)
        @lines.insert(@bottom, Line.new(@cols, style))
      end
      carriage_return
    end

    # -- Editing -----------------------------------------------------------

    def insert_chars(count, style)
      @lines[@y].insert(@x, count.clamp(0, @cols - @x), style)
    end

    def delete_chars(count, style)
      @lines[@y].delete(@x, count.clamp(0, @cols - @x), style)
    end

    def erase_chars(count, style)
      @lines[@y].erase(@x, count.clamp(0, @cols - @x), style)
    end

    # +mode+: 0 erases after the cursor, 1 before it, 2 everything.
    def erase_line(mode, style)
      from = mode.zero? ? @x : 0
      to = mode == 1 ? @x : @cols - 1
      @lines[@y].erase(from, to - from + 1, style)
      @lines[@y].wrapped = false unless mode == 1
      @pending_wrap = false
    end

    def erase_display(mode, style)
      rows = { 0 => ((@y + 1)...@rows), 1 => (0...@y), 2 => (0...@rows) }.fetch(mode)
      erase_line(mode, style) unless mode == 2
      rows.each do |row|
        @lines[row].erase(0, @cols, style)
        @lines[row].wrapped = false
      end
      return if rows.none?

      covered = ((@base + rows.min)..(@base + rows.max))
      @placements.reject! { |placement| placement.covers?(covered) }
    end

    def clear_history
      @history.clear
      @scroll_offset = 0
      drop_old_placements
    end

    # Moves the line of the cursor to the top and forgets everything above.
    def clear_above_cursor
      line = @lines[@y]
      @lines.each_index { |row| @lines[row] = Line.new(@cols) }
      @lines[0] = line
      @y = 0
      @placements.clear
      clear_history
    end

    # -- Viewport ----------------------------------------------------------

    # Positive counts scroll towards older lines.
    def scroll_viewport(count)
      @scroll_offset = (@scroll_offset + count).clamp(0, @history.size)
    end

    def visible_lines
      return @lines if @scroll_offset.zero?

      older = @history[-@scroll_offset, @rows] || []
      older + @lines.first(@rows - older.size)
    end

    # The absolute number of the first visible line.
    def viewport_top = @base - @scroll_offset

    def visible_placements
      visible = (viewport_top..(viewport_top + @rows - 1))
      @placements.select { |placement| placement.covers?(visible) }
    end

    def line_at(row)
      index = row - @base
      return @lines[index] if index >= 0

      index += @history.size
      @history[index] if index >= 0
    end

    # -- Size --------------------------------------------------------------

    def resize(cols, rows, reflow: true)
      reflow ? resize_with_reflow(cols, rows) : resize_grid(cols, rows)
      @cols = cols
      @rows = rows
      set_region(0, rows - 1)
      @scroll_offset = @scroll_offset.clamp(0, @history.size)
      move_to(@x, @y)
    end

    private

    def advance(count)
      @x += count
      return if @x < @cols

      @x = @cols - 1
      @pending_wrap = @autowrap
    end

    def wrap
      @lines[@y].wrapped = true
      linefeed
      @x = 0
    end

    def push_history(line)
      return unless @history_limit.positive?

      @history << line
      @scroll_offset += 1 if @scroll_offset.positive?
      return if @history.size <= @history_limit

      @history.shift
      @scroll_offset = @scroll_offset.clamp(0, @history.size)
    end

    def scroll_into_history(count)
      unless @placements.empty?
        below = @base + @bottom
        @placements.each { |placement| placement.row += count if placement.row > below }
      end
      @base += count
    end

    def drop_old_placements
      return if @placements.empty?

      oldest = @base - @history.size
      @placements.reject! { |placement| placement.last_row < oldest }
    end

    def move_placements(from, count)
      return if @placements.empty?

      region = ((@base + from)..(@base + @bottom))
      @placements.reject! do |placement|
        next unless region.cover?(placement.row)

        placement.row += count
        !region.cover?(placement.row)
      end
    end

    def resize_grid(cols, rows)
      extra = @lines.size - rows
      if extra.positive?
        above = (@y - rows + 1).clamp(0, extra)
        @lines.shift(above)
        @lines.pop(extra - above)
        @y -= above
      end
      @lines.each { |line| line.resize(cols) }
      @lines << Line.new(cols) while @lines.size < rows
    end

    def resize_with_reflow(cols, rows)
      first = @base - @history.size
      all = @history + @lines
      cursor = @history.size + @y
      all.pop while all.size > cursor + 1 && all.last.empty?
      full = all.size - @history.size >= @rows

      reflow = Reflow.new(all, cols)
      row, @x = reflow.locate(cursor, @x)
      lines = reflow.lines
      top = full ? [lines.size - rows, 0].max : reflow.locate(@history.size, 0).first
      top = [top, row - rows + 1].max
      relocate_placements(reflow, first, all.size)
      split_at(lines, top, cols, rows)
      @y = row - top
      @base = first + top
      trim_history
    end

    def split_at(lines, top, cols, rows)
      @history = lines.first(top)
      @lines = lines[top, rows] || []
      @lines << Line.new(cols) while @lines.size < rows
    end

    def trim_history
      excess = @history.size - @history_limit
      @history.shift(excess) if excess.positive?
    end

    def relocate_placements(reflow, first, count)
      @placements.each do |placement|
        index = placement.row - first
        placement.row = first + reflow.locate(index, 0).first if index.between?(0, count - 1)
      end
    end
  end
end
