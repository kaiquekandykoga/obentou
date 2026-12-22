# frozen_string_literal: true

module Obentou
  # Rewraps lines to a new width and tracks where positions end up.
  class Reflow
    attr_reader :lines

    def initialize(lines, cols)
      @source = lines
      @cols = cols
      @lines = []
      @starts = [] # Source index => [first new index of its paragraph, cells before it].
      build
    end

    # Maps a [row, column] of the source to the new lines.
    def locate(row, col)
      first, offset = @starts.fetch(row)
      offset += col
      index = first
      while (line = @lines[index]) && line.wrapped && offset >= used(line)
        offset -= used(line)
        index += 1
      end
      [index, [offset, @cols - 1].min]
    end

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
        @starts << [start, 0]
        @lines << @source[first].tap do |line|
          line.resize(@cols)
          line.wrapped = false
        end
      else
        split(*join(first, last, start))
      end
    end

    def join(first, last, start)
      chars = []
      styles = []
      first.upto(last) do |index|
        line = @source[index]
        count = index == last ? line.length : used(line)
        @starts << [start, chars.size]
        chars.concat(line.chars.first(count))
        styles.concat(line.styles.first(count))
      end
      [chars, styles]
    end

    def split(chars, styles)
      offset = 0
      loop do
        count = chunk_size(chars, offset)
        line = Line.from(chars[offset, count], styles[offset, count], wrapped: offset + count < chars.size)
        line.resize(@cols)
        @lines << line
        offset += count
        break if offset >= chars.size
      end
    end

    def chunk_size(chars, offset)
      return chars.size - offset if chars.size - offset <= @cols

      chars[offset + @cols] == Line::SPACER && @cols > 1 ? @cols - 1 : @cols
    end

    # A wrapped line has a blank last cell when a wide character did not fit.
    def used(line)
      following_gap = line.wrapped && line.chars.last == Line::BLANK && line.styles.last.equal?(Style::DEFAULT)
      following_gap ? line.size - 1 : line.size
    end
  end
end
