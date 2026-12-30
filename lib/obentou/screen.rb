# frozen_string_literal: true

require_relative "screen/commands"
require_relative "screen/editing"
require_relative "screen/following"
require_relative "screen/image_cutting"
require_relative "screen/last_character"
require_relative "screen/linefeeds"
require_relative "screen/margins"
require_relative "screen/page"
require_relative "screen/positions"
require_relative "screen/rectangles"
require_relative "screen/renewal"
require_relative "screen/repetition"

module Obentou
  # The grid of cells, its cursor, its scrollback history and the images on it.
  class Screen
    include Commands
    include Editing
    include Following
    include ImageCutting
    include LastCharacter
    include Linefeeds
    include Margins
    include Positions
    include Rectangles
    include Renewal
    include Repetition

    # An image after text that fills its last row belongs into the next one, and
    # that row has to exist. So where images follow a text, a blank counts as text
    # while it is rewrapped. +first+ is the absolute number of the first line.
    class ReflowWithImages < Reflow
      # Looks like the default style, but is another object: Line#length counts it.
      MARK = Style::DEFAULT.dup
      private_constant :MARK

      def initialize(lines, cols, placements, first)
        ends = {}
        placements.each do |placement|
          row = placement.row - first
          ends[row] ||= mark_end(lines[row], placement.col) unless row.negative?
        end
        super(lines, cols)
        ends.compact.each do |position|
          row, col = locate(*position)
          @lines[row].write(col, [Line::BLANK], Style::DEFAULT)
        end
      end

      private

      # Returns the column of the mark, or nil when the image needs none.
      def mark_end(line, col)
        return if line.nil? || line.wrapped

        x = line.length
        return if x > col || x == line.size

        line.write(x, [Line::BLANK], MARK)
        x
      end
    end
    private_constant :ReflowWithImages

    attr_reader :cols, :rows, :lines, :history, :x, :y, :scroll_offset, :base,
                :history_limit, :autowrap

    # +base+ is the absolute number of the first line of the grid. It grows
    # with every line that scrolls off the top.
    def initialize(cols:, rows:, history_limit: 0)
      @cols = cols
      @rows = rows
      @history_limit = history_limit
      @history = []
      @lines = Array.new(rows) { Line.new(cols) }
      @placements = []
      @commands = []
      @follower = @image_index = @full_row = nil
      @x = @y = @base = @scroll_offset = 0
      @autowrap = true
      @at_end = false
      @saved_position = [0, 0]
      reset_margins
    end

    # The last column was written and the cursor has not moved since: the next
    # character starts a new row.
    def pending_wrap = @at_end && @autowrap

    # -- Text --------------------------------------------------------------

    # Writes codepoints that are one cell wide each.
    def write(codes, style, insert: false)
      return write_between_margins(codes, style, insert) if @margins

      total = codes.size
      return write_inside(codes, total, style) unless insert || @at_end || @x + total >= @cols

      offset = 0
      while offset < total
        wrap(style) if @at_end && @autowrap
        count = [total - offset, @cols - @x].min
        line = @lines[@y]
        remember_edge(line, count, insert) if @x + count == @cols && offset + count == total
        cut_images(@x, count) unless @placements.empty?
        line.insert(@x, count, style.erased) if insert
        line.write(@x, count == total ? codes : codes[offset, count], style)
        offset += count
        @last_x = @x + count - 1
        advance(count)
        return replace_last(codes, style, insert) if offset < total && !@autowrap
      end
    end

    # Writes one character that can be wide or made of several codepoints.
    def put(char, width, style, insert: false)
      return put_between_margins(char, width, style, insert) if @margins

      wrap(style) if @at_end && @autowrap
      if @x + width > @cols
        return @last_x = nil if width > @cols || !room_at_end?(width, @cols)

        @autowrap ? wrap(style, gap: gap_at_end?) : @x = @cols - width
      end
      line = @lines[@y]
      remember_edge(line, 1, insert) if width == 1 && @x == @cols - 1
      cut_images(@x, width) unless @placements.empty?
      line.insert(@x, width, style.erased) if insert
      line.put(@x, char, width, style)
      @last_x = @x
      advance(width)
    end

    def autowrap=(enabled)
      @at_end = false if enabled && !@autowrap
      @autowrap = enabled
    end

    # -- Cursor ------------------------------------------------------------

    def move_to(x, y)
      @x = x.clamp(0, @cols - 1)
      @y = y.clamp(0, @rows - 1)
      @at_end = false
    end

    # Puts the cursor after something that ends right before column +x+. At the
    # end of the row, a wrap is pending, as after a character there.
    def move_after(x) = x < row_end ? move_to(x, @y) : place(row_end - 1, @y, pending: true)

    # Starts the next row now if a wrap is pending, as the next character would.
    def complete_wrap(style = Style::DEFAULT)
      wrap(style) if pending_wrap
    end

    # Movement stops at a margin unless it starts behind it.
    def move_by(dx, dy)
      low = @y >= @top ? @top : 0
      high = @y <= @bottom ? @bottom : @rows - 1
      x = @x + dx
      x = x.clamp(row_start, row_end - 1) if @margins
      move_to(x, (@y + dy).clamp(low, high))
    end

    def carriage_return
      @x = @margins ? row_start : 0
      @at_end = false
    end

    def linefeed(style = Style::DEFAULT)
      @at_end = false
      if @y == @bottom then scroll_up(1, style) unless @margins && !between_side_margins?
      elsif @y < @rows - 1 then @y += 1
      end
    end

    def reverse_linefeed(style = Style::DEFAULT)
      @at_end = false
      if @y == @top then scroll_down(1, style) unless @margins && !between_side_margins?
      elsif @y.positive? then @y -= 1
      end
    end

    # -- Scrolling ---------------------------------------------------------

    # The new lines at the bottom are +blank+ and copies of it.
    def scroll_up(count, style, from: @top, blank: nil)
      return scroll_cells(from, count, style) if @margins

      blank ||= Line.new(@cols, style)
      count = count.clamp(0, @bottom - from + 1)
      return if count.zero?

      from.zero? ? scroll_into_history(count) : move_marks(from, -count)
      unwrap_above(from) unless from.zero?
      @lines[@bottom].unwrap
      count.times do |index|
        line = @lines.delete_at(from)
        push_history(line) if from.zero?
        @lines.insert(@bottom, index.zero? ? blank : blank.dup)
      end
      drop_lost_marks if from.zero?
    end

    def scroll_down(count, style, from: @top)
      return scroll_cells(from, -count, style) if @margins

      count = count.clamp(0, @bottom - from + 1)
      return if count.zero?

      move_marks(from, count)
      unwrap_above(from)
      lost = @lines.slice!(@bottom - count + 1, count)
      @lines.insert(from, *renew_lines(lost, Line::BLANK, style))
      @lines[@bottom].unwrap
    end

    def insert_lines(count, style)
      return unless between_margins?

      scroll_down(count, style, from: @y)
      carriage_return
    end

    def delete_lines(count, style)
      return unless between_margins?

      @margins ? scroll_cells(@y, count, style) : cut_lines(count.clamp(0, @bottom - @y + 1), style)
      carriage_return
    end

    # -- History ----------------------------------------------------------

    def history_limit=(limit)
      @history_limit = limit
      trim_history
    end

    def clear_history
      @history.clear
      @scroll_offset = 0
      drop_lost_marks
    end

    # Takes over the text and the cursor of a screen of the same size, whose lines
    # have to belong to this one from now on.
    def show_page(page)
      @history = page.history
      @lines = page.lines
      @base = page.base
      self.position = page.position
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
      positions = [@saved_position, position]
      saved, cursor = reflow ? resize_with_reflow(cols, rows, positions) : resize_grid(cols, rows, positions)
      @cols = cols
      @rows = rows
      reset_margins
      forget_images
      trim_history
      self.position = saved
      save_position
      self.position = cursor
    end

    private

    # Most text ends before the row does, and then nothing else has to happen.
    def write_inside(codes, count, style)
      cut_images(@x, count) unless @placements.empty?
      @lines[@y].write(@x, codes, style)
      @x += count
      @last_x = @x - 1
    end

    # Whether a wide character that goes to the next row leaves an empty cell.
    def gap_at_end? = !@at_end && @lines[@y].chars[-1] == Line::BLANK

    # Without automatic wrapping, the rest of a text goes into the last column.
    def replace_last(codes, style, insert)
      line = @lines[@y]
      line.write(@x, [codes[-2]], style)
      remember_edge(line, 1, insert)
      line.write(@x, [codes[-1]], style)
    end

    # Where the next character goes: past the end of the row while a wrap is pending.
    def next_x = pending_wrap ? @x + 1 : @x

    def place(x, y, pending: false)
      move_to(x, y)
      @at_end = @autowrap && (x == @cols || (pending && @x == row_end - 1))
    end

    # Without automatic wrapping, a wide character that does not fit moves back
    # over blanks. As in xterm, it is lost instead of replacing other characters.
    def room_at_end?(width, edge) = @autowrap || @lines[@y].chars[edge - width, width].all?(Line::BLANK)

    def advance(count)
      @x += count
      return if @x < @cols

      @lines[@y].fill_gap
      @x = @cols - 1
      @at_end = true
    end

    # The line is marked last, since scrolling separates it from what follows.
    # On the last row below a scroll region nothing moves, and the text goes on
    # in the same line. Text between side margins fills no line of the grid.
    def wrap(style, gap: false)
      line = @lines[@y]
      linefeed(style.erased)
      if @margins then line.unwrap
      elsif !line.equal?(@lines[@y]) then line.wrap(gap:)
      end
      @x = @left
    end

    # The text of +row+ does not continue the row above it any more.
    def unwrap_above(row)
      line = row.zero? ? @history.last : @lines[row - 1]
      line&.unwrap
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
      if @bottom < @rows - 1
        keep_placements_below_region(count) unless @placements.empty?
        push_commands(count) if @last_command
        push_follower(count) if @follower
      end
      @base += count
    end

    # Images, commands and the follower stay on their text.
    def move_marks(from, count)
      move_placements(from, count)
      move_commands(from, count) if @last_command
      move_follower(from, count) if @follower
    end

    # This runs for every line that scrolls.
    def drop_lost_marks
      drop_lost_placements unless @placements.empty?
      drop_lost_commands unless @commands.empty?
    end

    # Returns where the +positions+ are now, and so does resize_with_reflow.
    def resize_grid(cols, rows, positions)
      above = 0
      extra = @lines.size - rows
      if extra.positive?
        above = (@y - rows + 1).clamp(0, extra)
        @lines.shift(above)
        @lines.pop(extra - above)
        @lines.last.unwrap if extra > above
        @base += above
        @placements.reject! { |placement| placement.row >= @base + rows }
      end
      @lines.each { |line| line.resize(cols) }
      @lines << Line.new(cols) while @lines.size < rows
      positions.map { |x, y| [x, y - above] }
    end

    def resize_with_reflow(cols, rows, positions)
      older = @history.size
      first = @base - older
      all = @history + @lines
      cursor = older + @y
      # An empty row that continues the one above can have an image.
      all.pop while all.size > cursor + 1 && all.last.empty? && !all[-2].wrapped
      full = all.size - older >= @rows

      reflow = ReflowWithImages.new(all, cols, @placements, first)
      lines = reflow.lines
      top = full ? [lines.size - rows, 0].max : reflow.locate(older, 0).first
      cursor_row = reflow.locate(cursor, next_x).first
      top = top.clamp(cursor_row - rows + 1, cursor_row)
      keep_view(top - reflow.locate(older - @scroll_offset, 0).first)
      relocate_placements(reflow, first)
      relocate_commands(reflow, first, cols)
      split_at(lines, top, cols, rows)
      positions.map { |x, y| place_on_screen(*reflow.locate(older + y, x), top, cols) }
    end

    # A saved cursor can be on a row that is not on the screen any more.
    def place_on_screen(row, x, top, cols)
      row -= top
      [limit_column(x, @lines[row.clamp(0, @lines.size - 1)], cols), row]
    end

    # Rewrapping drops the blanks at the end of a line. A position after them can
    # be right of a row that is full now: the next character must not replace the
    # last one there, so a wrap is pending.
    def limit_column(x, line, cols)
      return x if x <= cols

      line.chars.last == Line::BLANK ? cols - 1 : cols
    end

    # The user goes on reading the same text. At the bottom, the view stays there.
    def keep_view(offset)
      @scroll_offset = [offset, 0].max if @scroll_offset.positive?
    end

    # As in xterm, what is below the last row of a smaller screen is lost.
    def split_at(lines, top, cols, rows)
      @base += top - @history.size
      @placements.reject! { |placement| placement.row >= @base + rows }
      cut_commands(@base + rows)
      @history = lines.first(top)
      @lines = lines[top, rows] || []
      @lines.last&.unwrap if lines.size > top + rows
      @lines << Line.new(cols) while @lines.size < rows
    end

    def trim_history
      excess = @history.size - @history_limit
      @history.shift(excess) if excess.positive?
      @scroll_offset = @scroll_offset.clamp(0, @history.size)
      drop_lost_marks
    end
  end
end
