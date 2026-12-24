# frozen_string_literal: true

module Obentou
  module Input
    # Gives a short label to everything on the screen that is worth opening or
    # copying, so that a few keys choose it.
    class Hints
      # +kind+ is :link, :pattern, :ip, :path or :hash, and +pattern+ the one of
      # the user that found it. +row+ is absolute.
      Hint = Data.define(:label, :kind, :text, :row, :column, :pattern)

      # The keys that the fingers rest on.
      LETTERS = %w[a s d f g h j k l].freeze
      # In seconds, for one pattern of the user and one line.
      PATTERN_LIMIT = 0.02

      OCTET = /25[0-5]|2[0-4]\d|1\d\d|\d?\d/
      IP = /(?<![\w.])(?:(?:#{OCTET})\.){3}(?:#{OCTET})(?::\d{1,5})?(?!\w|\.\w)/
      HASH = /(?<![\p{Alnum}_-])(?:[0-9a-f]{64}|[0-9a-f]{7,40})(?![\p{Alnum}_-])/
      NAME = '[\p{L}\p{M}\p{N}_.@%+~\-/]'
      # Of a shell. A path that begins without it would be another one.
      VARIABLE = /\$(?:[A-Za-z_]\w*+|\{[A-Za-z_]\w*+\})/
      PATH = /(?:#{NAME}|#{VARIABLE})++(?::\d+(?::\d+)?)?/
      FILE_NAME = /[^.]\.\p{L}[\p{L}\p{N}]*\z/

      # Labels for so many hints, the short ones first. None is the beginning of
      # another one, so nothing has to end them.
      def self.names(count)
        return [] if count.zero?

        names = [""]
        used = 0
        while names.size - used < count || names.size == 1
          names.concat(LETTERS.map { |letter| "#{names[used]}#{letter}" })
          used += 1
        end
        names[used, count]
      end

      attr_reader :all

      # +patterns+ are regular expressions for other things to find.
      def initialize(screen, patterns: [])
        @screen = screen
        @patterns = patterns.to_h do |pattern|
          [pattern, Regexp.new(pattern.source, pattern.options & 7, timeout: PATTERN_LIMIT)]
        end
        @typed = ""
        @all = label(find)
      end

      def empty? = @all.empty?

      # What is left of the labels that begin with the typed letters, as
      # [row, column, text, :hint] in visible cells.
      def labels
        top = @screen.viewport_top
        fitting(@typed).filter_map do |hint|
          row = hint.row - top
          [row, hint.column, hint.label[@typed.length..], :hint] if row.between?(0, @screen.rows - 1)
        end
      end

      # Returns the hint when its label is complete. Other letters do nothing.
      def press(letter)
        typed = @typed + letter.downcase
        return if (hints = fitting(typed)).empty?

        @typed = typed
        hints.find { |hint| hint.label == typed }
      end

      # Takes the last letter back.
      def back = @typed = @typed.chop

      private

      def fitting(typed) = @all.select { |hint| hint.label.start_with?(typed) }

      # The new lines are at the bottom, so the labels begin there.
      def label(hints)
        hints = hints.sort_by { |hint| [-hint.row, hint.column] }
        texts = hints.map(&:text).uniq
        names = texts.zip(self.class.names(texts.size)).to_h
        hints.map { |hint| hint.with(label: names[hint.text]) }
      end

      def find
        row = @screen.viewport_top
        visible = (row..(row + @screen.rows - 1))
        hints = []
        while visible.cover?(row) && (passage = Passage.at(@screen, row))
          find_in(passage, visible, hints)
          row = passage.last + 1
        end
        hints
      end

      # What comes first takes its text away from the others.
      def find_in(passage, visible, hints)
        taken = Array.new(passage.text.bytesize)
        candidates(passage) do |kind, text, from, to, pattern|
          next if taken[from...to].any?

          taken.fill(true, from...to)
          row, column = passage.cells(from, to).find { |cells| visible.cover?(cells[0]) }
          hints << Hint.new(label: "", kind:, text:, row:, column:, pattern:) if row
        end
      end

      def candidates(passage)
        passage.each_link { |from, to, link| yield :link, link, from, to if link.match?(LinkFinder::SAFE) }
        @patterns.select! do |pattern, limited|
          passage.each_match(limited, limit: PATTERN_LIMIT) do |from, to|
            yield :pattern, passage.part(from, to), from, to, pattern
          end
          true
        rescue Regexp::TimeoutError, EncodingError
          false # It would be as slow with the next line.
        end
        LinkFinder.each_address(passage.text) { |text, from| yield :link, text, from, from + text.bytesize }
        passage.each_match(IP) { |from, to| yield :ip, passage.part(from, to), from, to }
        passage.each_match(PATH) do |from, to|
          text = path(passage.part(from, to))
          yield :path, text, from, from + text.bytesize if text
        end
        passage.each_match(HASH) do |from, to|
          text = passage.part(from, to)
          yield :hash, text, from, to if text.match?(/\d/) && text.match?(/[a-f]/)
        end
      end

      # A word is a path when it has a slash, or the number of a line.
      def path(text)
        name, place = text.match(/\A([^:]+)(:.*)?\z/).captures
        name = name.sub(%r{(?<=[^./])\.+\z}, "") unless place
        return if name.include?("//") || !name.match?(%r{\p{L}|\A[.~]+/})

        "#{name}#{place}" if name.include?("/") || (place && name.match?(FILE_NAME))
      end
    end
  end
end
