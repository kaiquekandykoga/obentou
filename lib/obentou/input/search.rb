# frozen_string_literal: true

module Obentou
  module Input
    # Looks for text on a screen and in its history. That can take seconds, so
    # +update+, +previous+ and +next+ only begin, and +step+ does a small part.
    class Search
      # In seconds: how long a step takes, and how long a pattern can take for
      # one line.
      BUDGET = 0.003
      PATTERN_LIMIT = 0.02
      # Parts of a pattern in which a capital is no letter to look for.
      NO_LETTERS = /\\[pP]\{[^{}]*\}|\\./
      # Parts that ask for capitals or small letters.
      LETTER_CASE = /\\[pP]\{\^?(?:Lu|Ll|Upper|Lower)|\[:\^?(?:upper|lower):/i

      # Where a scan goes on. +origin+ is a position, as [row, column].
      Scan = Struct.new(:direction, :origin, :row, :end, :wrapped)

      # +error+ says what is wrong with a regular expression, and +around+ where
      # the search went on to find the current match: at the :start or the :end.
      attr_reader :error, :query, :around

      def initialize(screen)
        @screen = screen
        @cols = screen.cols
        @home = [bottom_row + 1, 0]
        @query = ""
        @regexp = false
      end

      # The position of the match that was found. With another width, the text
      # is in other rows.
      def current = (@current if @cols == @screen.cols)

      def on?(screen) = @screen.equal?(screen)

      # Looks for the last match, from what was visible at first. Without a
      # capital in the +query+, small letters find capitals too.
      def update(query, regexp: false)
        return if query == @query && regexp == @regexp

        keep = query.start_with?(@query) && current
        @query = query
        @regexp = regexp
        @error = nil
        @pattern = compile(query, regexp)
        start(:previous, keep ? [keep[0], keep[1] + 1] : @home)
        @current = nil
      end

      # Begins to look for the match before, or after, the current one. Goes on
      # at the other end of the history.
      def previous = go(:previous)
      def next = go(:next)

      def searching? = !@scan.nil?

      # Returns true when the search has ended: there is a new current match, or none.
      def step(budget: BUDGET)
        return false unless @scan

        forget_old_width
        deadline = now + budget
        nil until !@scan || scan_passage || now > deadline
        @scan.nil?
      end

      # The visible matches as [row, column, count, kind]. The kind is :match or :current.
      def highlights
        return [] unless @pattern

        forget_old_width
        top = @screen.viewport_top
        visible = (top..bottom_row)
        ranges = []
        row = top
        while row <= bottom_row && (passage = Passage.at(@screen, row))
          each_match(passage) { |from, to| add_highlight(ranges, passage, from, to, visible) }
          row = passage.last + 1
        end
        ranges
      end

      # Scrolls to the current match, if it is not visible. Something can cover
      # the last rows.
      def reveal(covered: 0)
        return unless current

        row = current[0] - @screen.viewport_top
        @screen.scroll_viewport((@screen.rows / 2) - row) unless row.between?(0, @screen.rows - 1 - covered)
      end

      private

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      def first_row = @screen.base - @screen.history.size
      def last_row = @screen.base + @screen.rows - 1
      def bottom_row = @screen.viewport_top + @screen.rows - 1

      def compile(query, regexp)
        return if query.empty?

        letters = regexp ? query.gsub(NO_LETTERS, "") : query
        exact = letters.match?(/[[:upper:]]/) || (regexp && query.match?(LETTER_CASE))
        options = exact ? 0 : Regexp::IGNORECASE
        Regexp.new(regexp ? query : plain(query), options, timeout: PATTERN_LIMIT)
      rescue RegexpError => e
        fail_with(e.message[%r{\A(.*?): /}m, 1] || e.message)
      end

      # A character with an accent can be one codepoint, or two: both are the same
      # to a reader.
      def plain(query)
        return Regexp.escape(query) if query.ascii_only? || !query.valid_encoding?

        query.each_grapheme_cluster.map do |cluster|
          forms = [cluster, cluster.unicode_normalize(:nfc), cluster.unicode_normalize(:nfd)].uniq
          forms.one? ? Regexp.escape(cluster) : Regexp.union(forms).source.then { |source| "(?:#{source})" }
        end.join
      end

      def fail_with(message)
        @error = message
        @current = @scan = @pattern = nil
      end

      def forget_old_width
        return if @cols == @screen.cols

        @cols = @screen.cols
        @home = [last_row + 1, 0]
        @current = nil
        @scan = Scan.new(@scan.direction, @home, last_row, last_row) if @scan
      end

      def go(direction)
        forget_old_width
        return if @scan&.direction == direction

        start(direction, current || (direction == :next ? [@screen.viewport_top, -1] : [bottom_row + 1, 0]))
      end

      def start(direction, origin)
        @around = nil
        @scan = (Scan.new(direction, origin, origin[0].clamp(first_row, last_row), last_row) if @pattern)
      end

      # Returns true when there is nothing left to do.
      def scan_passage
        backwards = @scan.direction == :previous
        passage = Passage.at(@screen, @scan.row) if @scan.row.between?(first_row, @scan.end)
        return go_around(backwards) unless passage

        match = nearest(passage, backwards)
        return true unless @pattern # It was too slow.
        return finish(match) if match

        @scan.row = backwards ? passage.first - 1 : passage.last + 1
        origin = @scan.origin[0]
        finish if @scan.wrapped && (backwards ? passage.first <= origin : passage.last >= origin)
      end

      def go_around(backwards)
        return finish if @scan.wrapped

        @scan.wrapped = true
        @scan.end = last_row
        @scan.row = backwards ? last_row : first_row
        false
      end

      # Without a match, the whole history has none.
      def finish(match = nil)
        @current = match
        @around = (@scan.direction == :previous ? :end : :start) if match && @scan.wrapped
        @scan = nil
        true
      end

      # The first match of a passage in the direction of the scan. The ones on
      # the other side of the origin come after going around.
      def nearest(passage, backwards)
        offsets = []
        each_match(passage) { |from, _| offsets << from }
        return unless @pattern

        offsets.reverse! if backwards
        before = backwards ^ @scan.wrapped
        offsets.each do |offset|
          position = passage.position(offset)
          order = position <=> @scan.origin
          return position if @scan.wrapped && order.zero?
          return position if before ? order.negative? : order.positive?
        end
        nil
      end

      # A pattern that is too slow is given up.
      def each_match(passage, &)
        passage.each_match(@pattern, limit: PATTERN_LIMIT, &) if @pattern
      rescue Regexp::TimeoutError
        fail_with("the pattern takes too long")
      end

      def add_highlight(ranges, passage, from, to, visible)
        cells = passage.cells(from, to)
        kind = current && cells.first.first(2) == current ? :current : :match
        cells.each do |row, column, count|
          ranges << [row - visible.first, column, count, kind] if visible.cover?(row)
        end
      end
    end
  end
end
