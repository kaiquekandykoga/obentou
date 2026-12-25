# frozen_string_literal: true

require_relative "screen/commands"
require_relative "screen/editing"
require_relative "screen/following"
require_relative "screen/image_cutting"
require_relative "screen/last_character"
require_relative "screen/linefeeds"
require_relative "screen/renewal"

module Obentou
  # The grid of cells, its cursor, its scrollback history and the images on it.
  class Screen
    include Commands
    include Editing
    include Following
    include ImageCutting
    include LastCharacter
    include Linefeeds
    include Renewal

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

    # Where the cursor was when a program saved it.
    attr_accessor :saved_position
    attr_reader :cols, :rows, :lines, :history, :x, :y, :top, :bottom, :placements, :scroll_offset, :base,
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
      @follower = nil
      @x = @y = @base = @scroll_offset = 0
      @autowrap = true
      @at_end = false
      @saved_position = [0, 0]
      set_region(0, rows - 1)
    end

    # The last column was written and the cursor has not moved since: the next
    # character starts a new row.
    def pending_wrap = @at_end && @autowrap

    # -- Text --------------------------------------------------------------

    # Writes codepoints that are one cell wide each.
    def write(codes, style, insert: false)
      total = codes.size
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
      wrap(style) if @at_end && @autowrap
      if @x + width > @cols
        return @last_x = nil if width > @cols || !room_at_end?(width)

        @autowrap ? wrap(style, gap: @lines[@y].chars[-1] == Line::BLANK) : @x = @cols - width
      end
      line = @lines[@y]
      remember_edge(line, 1, insert) if width == 1 && @x == @cols - 1
      cut_images(@x, width) unless @placements.empty?
      line.insert(@x, width, style.erased) if insert
      line.put(@x, char, width, style)
      @last_x = @x
      advance(width)
    end

    # Writes a character many times, and as many of them at once as fit in a row:
    # a few bytes can ask for some screens full.
    def repeat(char, width, count, style, insert: false)
      return write([char] * count, style, insert:) if width == 1

      while count.positive?
        fitting = [count, (@cols - next_x) / width].min
        if fitting > 1 then write_wide(char, fitting, style, insert)
        else put(char, width, style, insert:)
        end
        count -= [fitting, 1].max
      end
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
    def move_after(x) = place([x, @cols].min, @y)

    # Starts the next row now if a wrap is pending, as the next character would.
    def complete_wrap(style = Style::DEFAULT)
      wrap(style) if pending_wrap
    end

    # Vertical movement stops at the scroll region when it starts inside.
    def move_by(dx, dy)
      low = @y >= @top ? @top : 0
      high = @y <= @bottom ? @bottom : @rows - 1
      move_to(@x + dx, (@y + dy).clamp(low, high))
    end

    def carriage_return = move_to(0, @y)

    # Like xterm, this also saves whether a wrap is pending.
    def save_position = @saved_position = position

    # Takes over the cursor and the scroll region of another screen of the same
    # size: as in xterm, both belong to the terminal.
    def continue_at(other)
      place(*other.position)
      set_region(other.top, other.bottom)
    end

    def position = [next_x, @y]

    def restore_position = place(*@saved_position)

    def linefeed(style = Style::DEFAULT)
      @at_end = false
      if @y == @bottom then scroll_up(1, style)
      elsif @y < @rows - 1 then @y += 1
      end
    end

    def reverse_linefeed(style = Style::DEFAULT)
      @at_end = false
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
      return if count.zero?

      from.zero? ? scroll_into_history(count) : move_marks(from, -count)
      unwrap_above(from) unless from.zero?
      @lines[@bottom].unwrap
      blank = Line.new(@cols, style)
      count.times do |index|
        line = @lines.delete_at(from)
        push_history(line) if from.zero?
        @lines.insert(@bottom, index.zero? ? blank : blank.dup)
      end
      drop_lost_marks if from.zero?
    end

    def scroll_down(count, style, from: @top)
      count = count.clamp(0, @bottom - from + 1)
      return if count.zero?

      move_marks(from, count)
      unwrap_above(from)
      count.times do
        @lines.delete_at(@bottom)
        @lines.insert(from, Line.new(@cols, style))
      end
      @lines[@bottom].unwrap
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
      move_marks(@y, -count)
      unwrap_above(@y)
      @lines[@bottom].unwrap
      count.times do
        @lines.delete_at(@y)
        @lines.insert(@bottom, Line.new(@cols, style))
      end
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
      set_region(0, rows - 1)
      trim_history
      place(*saved)
      save_position
      place(*cursor)
    end

    private

    # Writes a wide character +count+ times into the rest of a row, where it fits.
    def write_wide(char, count, style, insert)
      cells = count * 2
      cut_images(@x, cells) unless @placements.empty?
      line = @lines[@y]
      line.insert(@x, cells, style.erased) if insert
      line.write(@x, [char, Line::SPACER] * count, style)
      advance(cells)
    end

    # Without automatic wrapping, the rest of a text goes into the last column.
    def replace_last(codes, style, insert)
      line = @lines[@y]
      line.write(@x, [codes[-2]], style)
      remember_edge(line, 1, insert)
      line.write(@x, [codes[-1]], style)
    end

    # Where the next character goes: past the last column while a wrap is pending.
    def next_x = pending_wrap ? @cols : @x

    def place(x, y)
      move_to(x, y)
      @at_end = @autowrap && x == @cols
    end

    # Without automatic wrapping, a wide character that does not fit moves back
    # over blanks. As in xterm, it is lost instead of replacing other characters.
    def room_at_end?(width) = @autowrap || @lines[@y].chars.last(width).all?(Line::BLANK)

    def advance(count)
      @x += count
      return if @x < @cols

      @lines[@y].fill_gap
      @x = @cols - 1
      @at_end = true
    end

    # The line is marked last, since scrolling separates it from what follows.
    # On the last row below a scroll region nothing moves, and the text goes on
    # in the same line.
    def wrap(style, gap: false)
      line = @lines[@y]
      linefeed(style.erased)
      line.wrap(gap:) unless line.equal?(@lines[@y])
      @x = 0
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
      relocate_commands(reflow, first)
      split_at(lines, top, cols, rows)
      positions.map do |x, y|
        row, x = reflow.locate(older + y, x)
        row -= top
        [ends_in_text?(row, x, cols) ? cols : x, row]
      end
    end

    # Rewrapping drops the blanks at the end of a line. A position after them can
    # be right of a row that is full now: the next character must not replace the
    # last one there, so a wrap is pending.
    def ends_in_text?(row, x, cols)
      x > cols && @lines[row.clamp(0, @lines.size - 1)].chars.last != Line::BLANK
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

    def relocate_placements(reflow, first)
      @placements.each do |placement|
        index = placement.row - first
        next if index.negative?

        row, placement.col = reflow.locate(index, placement.col)
        placement.row = first + row
      end
    end
  end
end
