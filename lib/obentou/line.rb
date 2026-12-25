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

    # +changed+ is false as long as the line is like a new one in the default style.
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

    def insert(x, count, style)
      split_wide(x)
      split_wide(size - count)
      kept = size - x - count
      shift(x, @chars[x, kept], @styles[x, kept], count, style, blank_first: true)
    end

    def delete(x, count, style)
      split_wide(x)
      split_wide(x + count)
      kept = size - x - count
      shift(x, @chars[x + count, kept], @styles[x + count, kept], count, style, blank_first: false)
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

    private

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
      @chars[x..] = blank_first ? blanks + chars : chars + blanks
      @styles[x..] = blank_first ? blank_styles + styles : styles + blank_styles
      @gap = false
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
