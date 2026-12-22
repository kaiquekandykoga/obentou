# frozen_string_literal: true

module Obentou
  # One row of cells. Characters are codepoints, or strings when a cell holds
  # more than one codepoint. The second half of a wide character is a SPACER.
  class Line
    BLANK = 32
    SPACER = 0

    attr_reader :chars, :styles
    attr_accessor :wrapped, :cache

    def initialize(cols, style = Style::DEFAULT)
      @chars = Array.new(cols, BLANK)
      @styles = Array.new(cols, style)
      @wrapped = false
      @cache = nil
    end

    def self.from(chars, styles, wrapped: false)
      new(0).tap { |line| line.replace(chars, styles, wrapped:) }
    end

    def replace(chars, styles, wrapped:)
      @chars = chars
      @styles = styles
      @wrapped = wrapped
      @cache = nil
    end

    def size = @chars.size

    # Writes characters that are one cell wide.
    def write(x, codes, style)
      count = codes.size
      split_wide(x)
      split_wide(x + count)
      @chars[x, count] = codes
      @styles.fill(style, x, count)
      @cache = nil
    end

    def put(x, char, width, style)
      write(x, width == 2 ? [char, SPACER] : [char], style)
    end

    # Adds a combining mark to the character at +x+.
    def combine(x, mark)
      char = @chars[x]
      @chars[x] = (char.is_a?(String) ? char : char.chr(Encoding::UTF_8)) + mark
      @cache = nil
    end

    def erase(x, count, style)
      split_wide(x)
      split_wide(x + count)
      @chars.fill(BLANK, x, count)
      @styles.fill(style, x, count)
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
      if missing.positive?
        @chars.concat([BLANK] * missing)
        @styles.concat([Style::DEFAULT] * missing)
      else
        @chars = @chars.first(cols)
        @styles = @styles.first(cols)
      end
      @cache = nil
    end

    def spacer?(x) = @chars[x] == SPACER

    # The number of cells up to the last one that shows something.
    def length
      index = @chars.size
      index -= 1 while index.positive? && @chars[index - 1] == BLANK && @styles[index - 1].equal?(Style::DEFAULT)
      index
    end

    def empty? = length.zero?

    def text(from = 0, count = size)
      cells = @chars[from, count] || []
      cells.delete(SPACER)
      return cells.pack("U*") if cells.none?(String)

      cells.map { |char| char.is_a?(String) ? char : char.chr(Encoding::UTF_8) }.join
    end

    private

    def shift(x, chars, styles, count, style, blank_first:)
      blanks = [BLANK] * count
      blank_styles = [style] * count
      @chars[x..] = blank_first ? blanks + chars : chars + blanks
      @styles[x..] = blank_first ? blank_styles + styles : styles + blank_styles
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
