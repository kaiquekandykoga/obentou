# frozen_string_literal: true

require_relative "width_data"

module Obentou
  # Measures text in terminal cells.
  module Width
    ZERO = /\A[\p{Mn}\p{Me}\p{Cf}\u1160-\u11FF\u{D7B0}-\u{D7FF}]/
    EMOJI = /\A\p{Emoji}/
    EMOJI_PRESENTATION = "\uFE0F"
    # Thai and Lao. They join the consonant before them, but wcwidth, and so
    # every program, counts a cell for them.
    AM_VOWELS = "\u0E33\u0EB3"
    REGIONAL_INDICATORS = (0x1F1E6..0x1F1FF)

    # Characters that need segmentation or are not exactly one cell wide.
    COMPLEX = begin
      wide = WIDE_RANGES.map { |range| format("\\u{%<first>X}-\\u{%<last>X}", first: range.begin, last: range.end) }
      joining = '\p{M}\p{Cf}\u1160-\u11FF\u{D7B0}-\u{D7FF}\u{1F1E6}-\u{1F1FF}'
      Regexp.new("[#{joining}#{AM_VOWELS}[#{wide.join}&&[^#{joining}]]]")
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
        return 2 if REGIONAL_INDICATORS.cover?(first) || emoji_presentation?(cluster, first)

        vowels = cluster.count(AM_VOWELS)
        vowels.zero? ? of_codepoint(first) : width_with_vowels(first, vowels)
      end

      def of_codepoint(codepoint)
        return 1 if codepoint < 0x300

        @codepoints[codepoint] ||= measure(codepoint)
      end

      private

      def emoji_presentation?(cluster, first)
        cluster.include?(EMOJI_PRESENTATION) && first.chr(Encoding::UTF_8).match?(EMOJI)
      end

      def width_with_vowels(first, vowels)
        vowels += of_codepoint(first) unless AM_VOWELS.include?(first.chr(Encoding::UTF_8))
        [vowels, 2].min
      end

      def measure(codepoint)
        return 0 if codepoint.chr(Encoding::UTF_8).match?(ZERO)

        range = WIDE_RANGES.bsearch { |candidate| candidate.end >= codepoint }
        range&.cover?(codepoint) ? 2 : 1
      end
    end
  end
end
