# frozen_string_literal: true

require_relative "width_data"

module Obentou
  # Measures text in terminal cells.
  module Width
    ZERO = /\A[\p{Mn}\p{Me}\p{Cf}\u1160-\u11FF]/
    EMOJI_PRESENTATION = "\uFE0F"
    REGIONAL_INDICATORS = (0x1F1E6..0x1F1FF)

    # Characters that need segmentation or are not exactly one cell wide.
    COMPLEX = begin
      wide = WIDE_RANGES.map { |range| format("\\u{%<first>X}-\\u{%<last>X}", first: range.begin, last: range.end) }
      joining = '\p{M}\p{Cf}\u1160-\u11FF\u{1F1E6}-\u{1F1FF}'
      Regexp.new("[#{joining}[#{wide.join}&&[^#{joining}]]]")
    end
    private_constant :COMPLEX

    @codepoints = {}

    class << self
      # True when every character of +text+ is one cell wide and stands alone.
      def simple?(text) = text.ascii_only? || !text.match?(COMPLEX)

      # The width of one grapheme cluster: 0, 1 or 2 cells.
      def of(cluster)
        first = cluster.ord
        return of_codepoint(first) if cluster.length == 1

        # A format character can come before the character it belongs to.
        first = cluster.each_codepoint.find { |code| of_codepoint(code).positive? } if of_codepoint(first).zero?
        return 0 unless first
        return 2 if cluster.include?(EMOJI_PRESENTATION) || REGIONAL_INDICATORS.cover?(first)

        of_codepoint(first)
      end

      def of_codepoint(codepoint)
        return 1 if codepoint < 0x300

        @codepoints[codepoint] ||= measure(codepoint)
      end

      private

      def measure(codepoint)
        return 0 if codepoint.chr(Encoding::UTF_8).match?(ZERO)

        range = WIDE_RANGES.bsearch { |candidate| candidate.end >= codepoint }
        range&.cover?(codepoint) ? 2 : 1
      end
    end
  end
end
