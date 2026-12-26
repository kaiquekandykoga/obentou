# frozen_string_literal: true

require_relative "width_data"

module Obentou
  # Measures text in terminal cells.
  module Width
    # Marks that take space share the cell of their letter, also when they are not
    # in its cluster, as in Burmese. Those of Hangul are as wide as a syllable.
    ZERO = /\A[[\p{Mc}&&[^\u302E\u302F]]\p{Mn}\p{Me}\p{Cf}\p{Zl}\p{Zp}\u1160-\u11FF\u{D7B0}-\u{D7FF}]/
    EMOJI = /\A\p{Emoji}/
    EMOJI_PRESENTATION = "\uFE0F"
    # A skin tone after a character that can have one (UTS #51).
    SKIN_TONE = /\p{Emoji_Modifier_Base}\p{Emoji_Modifier}/
    # One after any other character. Ruby joins it to that, as UAX #29 says, but
    # wcwidth, and so every program, counts it as an emoji of its own.
    # The search is faster when what comes before the skin tone is looked at last.
    LONE_SKIN_TONE = /\p{Emoji_Modifier}(?<!\A.)(?<!\p{Emoji_Modifier_Base}.)(?<!\p{Emoji_Modifier_Base}\uFE0F.)/
    private_constant :LONE_SKIN_TONE
    LETTER = /\p{L}/
    # The vowel am of Thai and Lao, and the voicing marks of narrow kana. They
    # are one cell wide, but join the letter before them.
    JOINING_LETTERS = "\u0E33\u0EB3\uFF9E\uFF9F"
    REGIONAL_INDICATORS = (0x1F1E6..0x1F1FF)
    FLAG = /[\u{1F1E6}-\u{1F1FF}]{2}/

    # Characters that need segmentation or are not exactly one cell wide.
    COMPLEX = begin
      wide = WIDE_RANGES.map { |range| format("\\u{%<first>X}-\\u{%<last>X}", first: range.begin, last: range.end) }
      joining = '\p{M}\p{Cf}\p{Zl}\p{Zp}\u1160-\u11FF\u{D7B0}-\u{D7FF}\u{1F1E6}-\u{1F1FF}'
      Regexp.new("[#{joining}#{JOINING_LETTERS}[#{wide.join}&&[^#{joining}]]]")
    end
    private_constant :COMPLEX

    @codepoints = {}
    @letters = {}

    class << self
      # True when every character of +text+ is one cell wide and stands alone.
      def simple?(text) = text.ascii_only? || !text.match?(COMPLEX)

      # Yields the parts of +text+ that have cells of their own: its grapheme
      # clusters, and the skin tones that do not belong to the character before.
      def each_cluster(text, &)
        return enum_for(:each_cluster, text) unless block_given?
        return text.each_grapheme_cluster(&) unless text.match?(LONE_SKIN_TONE)

        text.each_grapheme_cluster do |cluster|
          index = lone_skin_tone(cluster)
          next yield cluster unless index

          yield cluster[0, index]
          # Without what was before it, the rest can be more than one cluster.
          each_cluster(cluster[index..], &)
        end
      end

      # Where the first skin tone is that does not belong to the character before
      # it, or nil. Looks at those from the index +from+ on.
      def lone_skin_tone(text, from = 0) = text.index(LONE_SKIN_TONE, from)

      # The width of one cluster: 0, 1 or 2 cells. A grapheme cluster of Ruby can be
      # several of #each_cluster, and then this is the width of all of them.
      def of(cluster)
        first = cluster.ord
        return of_codepoint(first) if cluster.length == 1
        return each_cluster(cluster).sum { |part| of(part) } if cluster.match?(LONE_SKIN_TONE)

        # A format character can come before the character it belongs to.
        first = cluster.each_codepoint.find { |code| of_codepoint(code).positive? } if of_codepoint(first).zero?
        return 0 unless first
        return cluster.match?(FLAG) ? 2 : 1 if REGIONAL_INDICATORS.cover?(first)
        return 2 if emoji_presentation?(cluster, first)

        width_of_letters(cluster).clamp(of_codepoint(first), 2)
      end

      def of_codepoint(codepoint)
        return 1 if codepoint < 0x300

        @codepoints[codepoint] ||= measure(codepoint)
      end

      private

      def emoji_presentation?(cluster, first)
        return true if cluster.match?(SKIN_TONE)

        cluster.include?(EMOJI_PRESENTATION) && first.chr(Encoding::UTF_8).match?(EMOJI)
      end

      # A cluster can have several letters, as in an Indic conjunct. wcwidth, and
      # so every program, counts the cells of each. A character has at most two.
      def width_of_letters(cluster)
        cluster.codepoints.sum { |code| @letters[code] ||= measure_letter(code) }
      end

      def measure_letter(codepoint)
        codepoint.chr(Encoding::UTF_8).match?(LETTER) ? of_codepoint(codepoint) : 0
      end

      def measure(codepoint)
        return 0 if codepoint.chr(Encoding::UTF_8).match?(ZERO)

        range = WIDE_RANGES.bsearch { |candidate| candidate.end >= codepoint }
        range&.cover?(codepoint) ? 2 : 1
      end
    end
  end
end
