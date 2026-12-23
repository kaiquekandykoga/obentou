# frozen_string_literal: true

module Obentou
  # Rewraps lines to a new width and tracks where positions end up.
  class Reflow
    attr_reader :lines

    def initialize(lines, cols)
      @source = lines
      @cols = cols
      @lines = []
      # Source index => [first new index of its paragraph, cells before each of
      # the new lines of the paragraph, cells of the paragraph before the row].
      @starts = []
      build
    end

    # Maps a [row, column] of the source to the new lines. The column is not
    # limited: it can be past the end of the new line, and so can the row when
    # it was below the last line of the source.
    def locate(row, col)
      return [@lines.size + row - @source.size, col] if row >= @source.size

      first, offsets, before = @starts.fetch(row)
      offset = before + col
      index = (offsets.bsearch_index { |start| start > offset } || offsets.size) - 1
      [first + index, offset - offsets[index]]
    end

    ONE_LINE = [0].freeze
    private_constant :ONE_LINE

    private

    def build
      index = 0
      while index < @source.size
        last = index
        last += 1 while @source[last].wrapped && last + 1 < @source.size
        append(index, last)
        index = last + 1
      end
    end

    def append(first, last)
      start = @lines.size
      if first == last && @source[first].length <= @cols
        @starts << [start, ONE_LINE, 0]
        @lines << @source[first].tap do |line|
          line.resize(@cols)
          line.unwrap
        end
      else
        offsets = []
        split(*join(first, last, start, offsets), offsets)
      end
    end

    def join(first, last, start, offsets)
      chars = []
      styles = []
      first.upto(last) do |index|
        line = @source[index]
        count = index == last ? line.length : used(line)
        @starts << [start, offsets, chars.size]
        chars.concat(line.chars.first(count))
        styles.concat(line.styles.first(count))
      end
      [chars, styles]
    end

    def split(chars, styles, offsets)
      offset = 0
      loop do
        count = chunk_size(chars, offset)
        line = Line.from(chars[offset, count], styles[offset, count])
        line.resize(@cols)
        @lines << line
        offsets << offset
        offset += count
        break if offset >= chars.size

        line.wrap(gap: count < @cols)
      end
    end

    def chunk_size(chars, offset)
      return chars.size - offset if chars.size - offset <= @cols

      chars[offset + @cols] == Line::SPACER && @cols > 1 ? @cols - 1 : @cols
    end

    def used(line) = line.gap? ? line.size - 1 : line.size
  end
end
