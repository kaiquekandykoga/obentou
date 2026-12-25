# frozen_string_literal: true

module Obentou
  module Input
    # Looks for text on a screen and in its history. That can take seconds, so
    # +update+, +previous+ and +next+ only begin, and +step+ does a small part.
    class Search
      # In seconds: how long a step takes, and how long a regular expression can
      # take for one line. A long one can have a match in every byte.
      BUDGET = 0.003
      PATTERN_LIMIT = 0.02
      LIMIT_PER_BYTE = 0.000002
      # Parts of a pattern in which a capital is no letter to look for.
      NO_LETTERS = /\\[pP]\{[^{}]*\}|\\./
      # Parts that ask for capitals or small letters.
      LETTER_CASE = /\\[pP]\{\^?(?:Lu|Ll|Upper|Lower)|\[:\^?(?:upper|lower):/i

      # Where a scan goes on. +origin+ is a position, as [row, column]. No row
      # above +settled+ has changed since the scan began.
      Scan = Struct.new(:direction, :origin, :row, :end, :settled, :wrapped)

      # +error+ says what is wrong with a regular expression, and +around+ where
      # the search went on to find the current match: at the :start or the :end.
      attr_reader :error, :query, :around

      def initialize(screen)
        @screen = screen
        @cols = screen.cols
        @home = [bottom_row + 1, 0]
        @query = ""
        @regexp = false
        @searched = 0
      end

      # The position of the match that was found. With another width, the text
      # is in other rows.
      def current = (@current if @cols == @screen.cols)

      def on?(screen) = @screen.equal?(screen)

      # Looks for the last match, from what was visible at first. Without a
      # capital in the +query+, small letters find capitals too.
      def update(query, regexp: false)
        return if query == @query && regexp == @regexp

        forget_old_width
        keep = query.start_with?(@query) && current
        @query = query
        @regexp = regexp
        @error = nil
        @pattern = compile(query, regexp)
        @searched = 0
        start(:previous, keep ? [keep[0], keep[1] + 1] : @home)
        @current = nil
      end

      # Begins to look for the match before, or after, the current one. Goes on
      # at the other end of the history.
      def previous = go(:previous)
      def next = go(:next)

      def searching? = !@scan.nil? || (!@pattern.nil? && @cols != @screen.cols)

      # Returns true when the search has ended: there is a new current match, or none.
      def step(budget: BUDGET)
        forget_old_width
        return false unless @scan

        deadline = now + budget
        nil until !@scan || scan_passage || now > deadline
        @scan.nil?
      end

      # The visible matches as [row, column, count, kind]. The kind is :match or
      # :current. Programs change the text, so this also notices when the current
      # match is gone, or when there is one at last.
      def highlights
        step if forget_old_width && !@asked
        # A higher screen takes rows back from the history.
        @searched = [@searched, settled_row].min
        matches = visible_matches
        look_again if !@scan && (current ? lost?(matches) : matches.any?)
        top = @screen.viewport_top
        matches.each_with_object([]) do |cells, ranges|
          kind = current?(cells) ? :current : :match
          cells.each { |row, column, count| ranges << [row - top, column, count, kind] if visible?(row) }
        end
      end

      # Scrolls to the current match, if it is not visible. Something can cover
      # the last rows. The view stays when the user has not asked for the match.
      def reveal(covered: 0)
        return unless current && @asked

        row = current[0] - @screen.viewport_top
        @screen.scroll_viewport((@screen.rows / 2) - row) unless row.between?(0, @screen.rows - 1 - covered)
      end

      private

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      # The rows of the history that are known to have no match are left out.
      def first_row = [@screen.base - @screen.history.size, @searched].max
      def last_row = @screen.base + @screen.rows - 1
      def bottom_row = @screen.viewport_top + @screen.rows - 1
      def visible?(row) = row.between?(@screen.viewport_top, bottom_row)

      def compile(query, regexp)
        return if query.empty?

        letters = regexp ? query.gsub(NO_LETTERS, "") : query
        exact = letters.match?(/[[:upper:]]/) || (regexp && query.match?(LETTER_CASE))
        options = exact ? 0 : Regexp::IGNORECASE
        Regexp.new(regexp ? query : plain(query), options, timeout: (PATTERN_LIMIT if regexp))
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

      # The text is in other rows now, so the search begins again. Returns nil
      # when it does not.
      def forget_old_width
        return if @cols == @screen.cols

        @cols = @screen.cols
        @home = [bottom_row + 1, 0]
        @current = nil
        @searched = 0
        start(@scan&.direction || :previous, @home, asked: !@scan.nil? && @asked)
      end

      # Most often one step is enough, and nobody sees that it was looking.
      def look_again
        @current = nil
        start(:previous, [bottom_row + 1, 0], asked: false)
        step
      end

      def go(direction)
        forget_old_width
        @asked = true
        return if @scan&.direction == direction

        start(direction, current || (direction == :next ? [@screen.viewport_top, -1] : [bottom_row + 1, 0]))
      end

      def start(direction, origin, asked: true)
        @asked = asked
        @around = nil
        row = origin[0].clamp(first_row, last_row)
        @scan = (Scan.new(direction, origin, row, last_row, settled_row) if @pattern)
      end

      # The history does not change, but a line can go on from there to the screen.
      def settled_row = [@screen.base - Passage::OVERLAP, 0].max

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
        @searched = @scan.settled unless match
        @around = (@scan.direction == :previous ? :end : :start) if match && @scan.wrapped && @asked
        @scan = nil
        true
      end

      # The first match of a passage in the direction of the scan. The ones on
      # the other side of the origin come after going around.
      def nearest(passage, backwards)
        offsets = []
        each_match(passage) { |from, _| offsets << from }
        return if @pattern.nil? || offsets.empty?

        origin = @scan.origin
        if @scan.wrapped
          position = passage.position(backwards ? offsets.last : offsets.first)
          order = position <=> origin
          return (position if backwards ? order >= 0 : order <= 0)
        end

        beyond = offsets.bsearch_index { |offset| (passage.position(offset) <=> origin) >= (backwards ? 0 : 1) }
        beyond = (beyond || offsets.size) - 1 if backwards
        passage.position(offsets[beyond]) if beyond && !beyond.negative?
      end

      def current?(cells) = @current && cells[0][0] == @current[0] && cells[0][1] == @current[1]

      # Whether the current match is gone. It can be outside of what is visible.
      def lost?(matches)
        return false if matches.any? { |cells| current?(cells) }

        passage = Passage.at(@screen, @current[0]) or return true
        each_match(passage) { |from, _| return false if passage.position(from) == @current }
        true
      end

      # The cells of every match that is visible, or a part of it.
      def visible_matches
        matches = []
        row = @screen.viewport_top
        while @pattern && row <= bottom_row && (passage = Passage.at(@screen, row))
          visible = passage.offsets(row, bottom_row)
          offsets = []
          each_match(passage) { |from, to| offsets << [from, to] if from < visible.end && to > visible.begin }
          offsets.each { |from, to| matches << passage.cells(from, to) }
          row = passage.last + 1
        end
        @pattern ? matches : []
      end

      # A pattern that is too slow is given up.
      def each_match(passage, &)
        limit = PATTERN_LIMIT + (passage.size * LIMIT_PER_BYTE) if @regexp
        passage.each_match(@pattern, limit:, &) if @pattern
      rescue Regexp::TimeoutError
        fail_with("the pattern takes too long")
      end
    end
  end
end
