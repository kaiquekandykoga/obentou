# frozen_string_literal: true

module Obentou
  # One row of cells. Characters are codepoints, or strings when a cell holds
  # more than one codepoint. The second half of a wide character is a SPACER.
  class Line
    BLANK = 32
    SPACER = 0

    # The longest emoji sequences have about 10 codepoints. Without a limit, a
    # program could grow a cell forever.
    CODEPOINT_LIMIT = 32

    # What selective erasing has to know about a line, and what takes long to find:
    # the +gaps+ between the protected cells, as [column, count], and the style in
    # which all of them are +blank+ already, or nil.
    Protection = Data.define(:gaps, :blank)
    UNPROTECTED = Protection.new(gaps: [[0, Float::INFINITY]].freeze, blank: nil)
    private_constant :Protection, :UNPROTECTED

    # +changed+ is false as long as the line is like a new one in the default style.
    # Every change sets it to true. Until the next one, it can also be a Protection,
    # or the line that this one is a copy of: so those are forgotten in time, and
    # writing takes no longer.
    attr_reader :chars, :styles, :wrapped, :changed
    attr_accessor :cache

    def initialize(cols, style = Style::DEFAULT)
      @chars = Array.new(cols, BLANK)
      @styles = Array.new(cols, style)
      @wrapped = false
      @gap = false
      @changed = !style.equal?(Style::DEFAULT)
      @cache = nil
    end

    # Ruby copies the cells only when one of the lines changes. So for wide lines
    # this takes much less time than building another one.
    def initialize_copy(line)
      super
      @chars = @chars.dup
      @styles = @styles.dup
    end

    # Returns a line that looks like +row+ and continues nowhere: this one if it was
    # made so and has not changed since, or else a copy. +row+ must never change.
    def renew(row)
      return row.copy unless row.changed ? @changed.equal?(row) : !@changed

      @cache = nil
      unwrap
      self
    end

    def self.from(chars, styles)
      new(0).tap { |line| line.replace(chars, styles) }
    end

    def replace(chars, styles)
      @chars = chars
      @styles = styles
      @changed = true
      @cache = nil
      unwrap
    end

    # Marks the next line as the continuation of this one. +gap+ says that the
    # last cell is empty because a wide character did not fit in it.
    def wrap(gap: false)
      @wrapped = @changed = true
      @gap = gap
    end

    def unwrap
      @wrapped = false
      @gap = false
    end

    def gap? = @gap

    # What a program writes into the gap is text.
    def fill_gap = @gap = false

    def size = @chars.size

    # Writes characters that are one cell wide.
    def write(x, codes, style)
      count = codes.size
      split_wide(x)
      split_wide(x + count)
      @chars[x, count] = codes
      @styles.fill(style, x, count)
      @changed = true
      @cache = nil
    end

    def put(x, char, width, style)
      write(x, width == 2 ? [char, SPACER] : [char], style)
    end

    # Puts back what a cell showed before.
    def restore(x, char, style, gap: @gap)
      @chars[x] = char
      @styles[x] = style
      @gap = gap
      @changed = true
      @cache = nil
    end

    # Adds combining marks to the character at +x+, as many as a cell can hold.
    def combine(x, marks)
      char = @chars[x]
      room = CODEPOINT_LIMIT - (char.is_a?(String) ? char.length : 1)
      return unless room.positive?

      marks = marks[0, room] if marks.length > room
      @chars[x] = (char.is_a?(String) ? char : char.chr(Encoding::UTF_8)) + marks
      @changed = true
      @cache = nil
    end

    def erase(x, count, style)
      split_wide(x)
      split_wide(x + count)
      @chars.fill(BLANK, x, count)
      @styles.fill(style, x, count)
      @changed = true
      @cache = nil
    end

    # Does the same with the cells that are not protected. A program can ask for it
    # thousands of times at once, so nothing is done again before the next change.
    def erase_unprotected(x, count, style)
      known = protection
      return if known.blank == style

      each_gap(x, count) { |first, size| erase(first, size, style) }
      @changed = known.with(blank: count == size ? style : nil)
    end

    # The cells between protected ones, as [column, count]. The last count can be
    # larger than the line.
    def gaps = protection.gaps

    # Yields those that are in a range, or their parts there.
    def each_gap(x, count)
      stop = x + count
      gaps.each do |first, size|
        from = [first, x].max
        to = [first + size, stop].min
        yield from, to - from if from < to
      end
    end

    # Whether any of these cells is protected.
    def protected_in?(x, count)
      gap, size = gaps.bsearch { |first, width| first + width > x }
      gap.nil? || gap > x || gap + size < x + count
    end

    # The cells from the column +stop+ on stay where they are.
    def insert(x, count, style, stop = size)
      split_wide(x)
      split_wide(stop)
      split_wide(stop - count)
      kept = stop - x - count
      shift(x, @chars[x, kept], @styles[x, kept], count, style, blank_first: true)
    end

    def delete(x, count, style, stop = size)
      split_wide(x)
      split_wide(stop)
      split_wide(x + count)
      kept = stop - x - count
      shift(x, @chars[x + count, kept], @styles[x + count, kept], count, style, blank_first: false)
    end

    # The characters and the styles of some cells. The half of a wide character
    # whose other one is not among them is a blank.
    def cells(x, count)
      chars = @chars[x, count]
      chars[-1] = BLANK if spacer?(x + count)
      chars[0] = BLANK if spacer?(x)
      [chars, @styles[x, count]]
    end

    # Replaces cells by those that #cells has returned.
    def paste(x, chars, styles)
      split_wide(x)
      split_wide(x + chars.size)
      @chars[x, chars.size] = chars
      @styles[x, styles.size] = styles
      @changed = true
      @cache = nil
    end

    # Prepares cells for #take_cells, in all lines that take part. They continue
    # nowhere, and no wide character reaches over the edges.
    def separate(x, count)
      split_wide(x)
      split_wide(x + count)
      unwrap
      @cache = nil
    end

    # Takes over the same cells of another line. This runs for every row of a pane
    # that scrolls.
    def take_cells(line, x, count)
      @chars[x, count] = line.chars[x, count]
      @styles[x, count] = line.styles[x, count]
      @changed = true
      @cache = nil
    end

    def resize(cols)
      split_wide(cols) if cols < size
      missing = cols - size
      unwrap unless missing.zero?
      if missing.positive?
        @chars.concat([BLANK] * missing)
        @styles.concat([Style::DEFAULT] * missing)
      else
        @chars = @chars.first(cols)
        @styles = @styles.first(cols)
      end
      @changed = true
      @cache = nil
    end

    def spacer?(x) = @chars[x] == SPACER
    def protected?(x) = @styles[x].protected?

    # Whether the last character stays when the line is erased selectively. The
    # gap before a wide character that did not fit is none.
    def end_protected? = protected?(@gap ? -2 : -1)

    # The number of cells up to the last one that shows something.
    def length
      index = @chars.size
      index -= 1 while index.positive? && @chars[index - 1] == BLANK && plain?(@styles[index - 1])
      index
    end

    def empty? = length.zero?

    def text(from = 0, count = size) = join(@chars[from, count] || [])

    # The text without the prompts in it.
    def typed_text(from = 0, count = size)
      cells = @chars[from, count] || []
      join(cells.reject.with_index(from) { |_, x| @styles[x].prompt? })
    end

    protected

    # A copy of a new line is as good as a new one.
    def copy
      line = dup
      line.copied_from(self) if @changed
      line
    end

    def copied_from(row) = @changed = row

    private

    def protection
      return UNPROTECTED unless @changed

      @changed = find_protection unless @changed.is_a?(Protection)
      @changed
    end

    # Neighbours mostly share their style.
    def find_protection
      gaps = []
      start = 0 # Of a gap, or nil in protected cells.
      previous = nil
      @styles.each_with_index do |style, x|
        next if style.equal?(previous)

        previous = style
        next if style.protected? == start.nil?

        gaps << [start, x - start] if start&.<(x)
        start = start ? nil : x
      end
      return UNPROTECTED if start&.zero?

      gaps << [start, size - start] if start
      Protection.new(gaps:, blank: nil)
    end

    # Only the object counts, or an equal one of protected cells: see ReflowWithImages.
    def plain?(style) = style.equal?(Style::DEFAULT) || style == Style::PROTECTED_DEFAULT

    # Changes +cells+.
    def join(cells)
      cells.delete(SPACER)
      return cells.pack("U*") if cells.none?(String)

      cells.map { |char| char.is_a?(String) ? char : char.chr(Encoding::UTF_8) }.join
    end

    def shift(x, chars, styles, count, style, blank_first:)
      blanks = [BLANK] * count
      blank_styles = [style] * count
      width = count + chars.size
      @chars[x, width] = blank_first ? blanks + chars : chars + blanks
      @styles[x, width] = blank_first ? blank_styles + styles : styles + blank_styles
      @gap = false if x + width == size
      @changed = true
      @cache = nil
    end

    # Blanks a wide character that a change starting at +x+ would cut in half.
    def split_wide(x)
      return unless x.positive? && @chars[x] == SPACER

      @chars[x - 1] = BLANK
      @chars[x] = BLANK
    end
  end
end
