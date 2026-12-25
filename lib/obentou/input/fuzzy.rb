# frozen_string_literal: true

module Obentou
  module Input
    # Finds the texts that somebody means with a few letters. It only looks for
    # plain text, from the left to the right: no query takes much longer than
    # another one.
    class Fuzzy
      # What makes a match of a word worse. No query has so many words that some
      # which are not at a start are worse than one with scattered letters.
      MIDDLE = 1
      SEPARATED = 2
      SCATTERED = 1000

      # Nobody leaves letters out of a longer word, but it would take long to look for.
      SCATTERED_LIMIT = 32

      # Stands before every word in a copy of the text, so that a start is plain
      # text too. Regular expressions that know a start take much longer.
      START = "\0"
      # The ASCII ones, for String#tr. All of them end a word.
      SIGNS = "!-/:-@[-`{-~"

      # Where a word has parts. An option such as "-r" begins with a sign, and has none.
      JOINT = /(?<=[^_-])[_-]+/

      Word = Data.define(:text, :marked, :letters, :first, :parts)

      def initialize(texts)
        @texts = texts.map { |text| comparable(text) }
        @marked = @texts.map { |text| mark(text) }
      end

      # The places of the texts that have all words of the query, the best first.
      def search(query)
        words = comparable(query).split.uniq.map { |text| word(text) }
        return [*0...@texts.size] if words.empty?

        places = @texts.each_index.group_by { |index| penalty(index, words) }
        places.delete(nil)
        places.sort_by(&:first).flat_map(&:last)
      end

      private

      # A character with an accent can be one codepoint, or a letter and its accent.
      # In the longer form, the letter alone finds it too.
      def comparable(text)
        text = text.downcase
        text.ascii_only? ? text : text.unicode_normalize(:nfd)
      end

      def mark(text) = START + text.tr(SIGNS, " ").gsub(" ", " #{START}")

      def word(text)
        parts = text.match?(JOINT) ? text.split(JOINT).uniq.map { |part| word(part) } : []
        Word.new(text:, marked: mark(text), letters: text.chars, first: START + text[0], parts:)
      end

      # nil when a word does not match.
      def penalty(index, words)
        words.reduce(0) do |sum, word|
          penalty = penalty_of_word(@texts[index], @marked[index], word)
          penalty = [penalty, penalty_of_parts(index, word)].compact.min if word.parts.any? && penalty != 0
          break unless penalty

          sum + penalty
        end
      end

      # Actions have a blank where the configuration has "_". A text with the sign
      # itself is better.
      def penalty_of_parts(index, word) = penalty(index, word.parts)&.+(SEPARATED)

      def penalty_of_word(text, marked, word)
        if text.include?(word.text) then marked.include?(word.marked) ? 0 : MIDDLE
        elsif word.letters.size <= SCATTERED_LIMIT && scattered?(text, word.letters, 0)
          SCATTERED + (scattered_from_start?(marked, word) ? 0 : MIDDLE)
        end
      end

      def scattered_from_start?(marked, word)
        place = marked.byteindex(word.first)
        !place.nil? && scattered?(marked, word.letters, place)
      end

      def scattered?(text, letters, place)
        letters.all? do |letter|
          place = text.byteindex(letter, place) and place += letter.bytesize
        end
      end
    end
  end
end
