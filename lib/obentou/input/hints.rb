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
      IPV4 = /(?:(?:#{OCTET})\.){3}(?:#{OCTET})/
      IP = /(?<![\w.])#{IPV4}(?::\d{1,5})?(?!\w|\.\w)/
      # Of version 6. Whether it is one shows only when its parts are counted. The
      # brackets are for the port: without one, they are around the address.
      IPV6_PARTS = /(?=\h{0,4}:\h{0,4}:)[\h:.]++(?:%[\w-]++(?:\.[\w-]++)*+)?/
      IPV6 = /(?<![\p{Alnum}_:.])(?:\[#{IPV6_PARTS}\]:\d{1,5}|#{IPV6_PARTS})(?![\p{Alnum}_])/
      # What a sentence puts after an address, but not the "::" at its end.
      IPV6_END = /(?<!\.)\.+\z|(?<!:):\z/
      IPV6_LENGTH = 45
      HASH = /(?<![\p{Alnum}_-])(?:[0-9a-f]{64}|[0-9a-f]{7,40})(?![\p{Alnum}_-])/
      NAME = '[\p{L}\p{M}\p{N}_.@%+~\-]'
      # Of a shell. A path that begins without it would be another one.
      VARIABLE = /\$(?:[A-Za-z_]\w*+|\{[A-Za-z_]\w*+\})/
      # What a shell needs a backslash before. Those that have a meaning in regular
      # expressions too, as "|", are not here.
      ESCAPABLE = /[ &'"!$;,=(\[{#]/
      # Shows that the sign before is inside a path, and not after it.
      INSIDE = %r{(?=\.*+(?:(?!\.)#{NAME}|[/$]|\\#{ESCAPABLE}))}
      ESCAPED = /\\(?![(\[{])#{ESCAPABLE}#{INSIDE}/
      WORD = /#{NAME}|#{VARIABLE}|#{ESCAPED}/
      # The place in a file, as some compilers write it.
      PLACE = /[(\[]\d++[)\]](?!#{INSIDE})/
      # Only braces have slashes and commas in them: "a(b/c)" is a call.
      BRACKETS = lambda do |word|
        %r{\((?:#{word})++\)|\[(?:#{word})++\]|\{(?:#{word}|[,/])++\}|
           \\\((?:#{word})++\\\)|\\\[(?:#{word})++\\\]|\\\{(?:#{word}|[,/])++\\\}}x
      end
      # Brackets that are closed in a path belong to it, also with others in them.
      BRACKETED = /(?!#{PLACE})#{BRACKETS.call(/#{WORD}|#{BRACKETS.call(WORD)}/)}/
      # Before the first slash, brackets can be around the path, or those of a call.
      FIRST_NAME = %r{(?!#{ESCAPED})(?:#{WORD}|(?<!\$)#{BRACKETED}(?=/))++}
      OTHER_NAMES = %r{/(?:#{WORD}|/|#{BRACKETED})*+}
      PATH = /(?:#{FIRST_NAME}(?:#{OTHER_NAMES})?|#{OTHER_NAMES})(?::\d+(?::\d+)?)?/
      # What a compiler has before a directory, as in "-I/usr/include".
      OPTION = %r{\A-[A-Za-z](?=(?:~|\.{0,2}|#{VARIABLE})/)}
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
      # +local_host+ tells whether a name is the one of this computer.
      def initialize(screen, patterns: [], local_host: FileAddress::LOCAL_HOST)
        @screen = screen
        @local_host = local_host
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
          next unless text

          row, column = passage.cells(from, to).find { |cells| visible.cover?(cells[0]) }
          hints << Hint.new(label: "", kind:, text:, row:, column:, pattern:) if row
        end
      end

      # Yields what a hint needs, and the part of the text that it is about. A
      # part without a hint, which has nil as its text, is not for the others.
      def candidates(passage, &)
        hyperlinks(passage, &)
        own_candidates(passage, &)
        LinkFinder.each_address(passage.text) { |text, from| yield :link, text, from, from + text.bytesize }
        passage.each_match(FileAddress::PATTERN) do |from, to|
          yield :path, FileAddress.path(passage.part(from, to), local_host: @local_host), from, to
        end
        computers(passage, &)
        passage.each_match(PATH) do |from, to|
          text = passage.part(from, to)
          from += text.slice!(OPTION).to_s.bytesize
          text = path(text)
          yield :path, text, from, from + text.bytesize if text
        end
        passage.each_match(HASH) do |from, to|
          text = passage.part(from, to)
          yield :hash, text, from, to if text.match?(/\d/) && text.match?(/[a-f]/)
        end
      end

      # The text of one that leads to another computer can still be a path.
      def hyperlinks(passage)
        passage.each_link do |from, to, link|
          next yield :link, link, from, to if link.match?(LinkFinder::SAFE)

          path = FileAddress.path_of_link(link, local_host: @local_host)
          yield :path, path, from, to if path
        end
      end

      def own_candidates(passage)
        @patterns.select! do |pattern, limited|
          passage.each_match(limited, limit: PATTERN_LIMIT) do |from, to|
            yield :pattern, passage.part(from, to), from, to, pattern
          end
          true
        rescue Regexp::TimeoutError, EncodingError
          false # It would be as slow with the next line.
        end
      end

      # An address of version 6 can have one of version 4 in it.
      def computers(passage)
        passage.each_match(IPV6) do |from, to|
          text = passage.part(from, to).sub(IPV6_END, "")
          yield :ip, text, from, from + text.bytesize if ipv6?(text)
        end
        passage.each_match(IP) { |from, to| yield :ip, passage.part(from, to), from, to }
      end

      # Eight groups of digits, or fewer with a "::". Names in programs have "::"
      # too, but seldom a digit.
      def ipv6?(text)
        address = text[/[\h:.]+/]
        return false if address.length > IPV6_LENGTH || !address.match?(/\d/)

        # The last two groups can be written as an address of version 4.
        first, last, more = address.sub(/(?<=:)#{IPV4}\z/o, "0:0").split("::", -1)
        groups = [first, *last].flat_map { |part| part.split(":", -1) }
        groups.all?(/\A\h{1,4}\z/) && more.nil? && (last ? groups.size < 8 : groups.size == 8)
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
