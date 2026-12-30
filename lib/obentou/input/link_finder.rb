# frozen_string_literal: true

module Obentou
  module Input
    # Finds the address under the mouse. A program can put any address behind
    # any text, so only the kinds that a browser handles are accepted.
    module LinkFinder
      SAFE = %r{\A(?:https?|ftp)://|\Amailto:}i
      # Lines and blocks of a drawn box, and the punctuation of Chinese and
      # Japanese. Other characters can be a part of an address.
      ENDINGS = "\u2500-\u259F\u3000-\u3002\u3008-\u3011\u3014-\u301B\u301D-\u301F" \
                "\uFF08\uFF09\uFF0C\uFF3B\uFF3D\uFF5B\uFF5D\uFF5F-\uFF64"
      # Not in the middle of the name of another scheme, as "sftp" and "svn+ssh".
      WHOLE_SCHEME = /(?<![a-z0-9])(?<![a-z0-9][+.-])/i
      START = %r{(?:https?|#{WHOLE_SCHEME}ftp)://}i
      # Those of repositories and sockets too. No browser opens them.
      ANY_START = %r{#{START}|(?<!\p{Alnum})(?<!\p{Alnum}[+.-])(?i:(?:git\+)?ssh|git|sftp|wss?)://}
      # Between two addresses of a list. One without such a sign before it, as in
      # "https://a.b/?u=https://c.d", is a part of the other one.
      JOINT = %r{[,;|](?=(?:https?|s?ftp|file|(?:git\+)?ssh|git|wss?)://|mailto:)}i
      SIGN = /(?!#{JOINT})[^[:space:]<>"'`\\#{ENDINGS}]/
      # Inside a word, but not before the "s" that a sentence puts after an address.
      APOSTROPHE = %r{(?<=\p{Alnum})'(?=\p{Alnum})(?!s(?![_\-/%.~+=]?\p{Alnum}))}
      # After an apostrophe, the next one is the end.
      ADDRESSES = [START, ANY_START].to_h do |start|
        [start, /(?<=')#{start}#{SIGN}++|(?<!')#{start}(?:#{SIGN}|#{APOSTROPHE})++/]
      end
      # Quotes are here too, as some languages end with what others begin with.
      PUNCTUATION = ".,;:!?*|\u2026\uFF01\uFF0E\uFF1A\uFF1B\uFF1F\u00AB\u00BB\u2018\u2019\u201C\u201D\u2039\u203A"
      BRACKETS = { ")" => "(", "]" => "[", "}" => "{" }.freeze
      OPENING = /[(\[{]/
      # In each direction: a program can write one line without an end.
      JOINED_ROWS = 32
      # The beginning of an address, and something after it.
      COMPLETE = %r{://.}

      # +x+ and +y+ are visible cells. In a +pane+, an address can go on in its next row.
      def self.find(screen, x, y, pane: nil)
        row = screen.viewport_top + y
        area = pane || screen
        x -= pane.left if pane
        line = area.line_at(row) or return
        link = line.styles[x]&.link
        return link[SAFE] && link if link

        before = text_before(area, row)
        address_at(before + text_of(line) + text_after(area, row), before.length + line.text(0, x + 1).length - 1)
      end

      # Yields every address in a text that begins with +start+, and its place in bytes.
      def self.each_address(text, start: START)
        text.scan(ADDRESSES.fetch(start)) do
          match = Regexp.last_match
          offset = match.byteoffset(0)[0]
          before = text.byteslice(offset - 1) if offset.positive?
          each_part(match[0], start, before) do |from, to|
            address = without_trailing(match[0].byteslice(from...to))
            yield address, offset + from if address.match?(COMPLETE)
          end
        end
      end

      # Yields where the addresses begin and end that stand in a text without a
      # space, as in "[![a](https://b.c/d.png)](https://e.f)". A bracket that was not
      # opened ends one if the opening one is right +before+ it, or if another bracket
      # and another address follow. Reads the text once: it can be long, and have a
      # lot of them.
      def self.each_part(text, start, before)
        from = to = 0
        opened = Hash.new(0)
        limit = last_opening(text, start)
        text.each_char do |char|
          to += char.bytesize
          break if to > limit && !BRACKETS.value?(before)
          next if to <= from

          if BRACKETS.value?(char) then opened[char] += 1
          elsif (opening = BRACKETS[char])
            next opened[opening] -= 1 if opened[opening].positive?
            next if to > limit && opening != before

            yield from, to - 1
            from = text.byteindex(start, to)
            break unless from

            before = text.byteslice(from - 1)
            opened.clear
          end
        end
        yield from, text.bytesize if from
      end

      # Where the last bracket opens that has an address after it, or 0.
      def self.last_opening(text, start)
        address = text.byterindex(start)
        address.positive? ? text.byterindex(OPENING, address) || 0 : 0
      end

      def self.address_at(text, index)
        place = text[0, index].bytesize
        each_address(text) { |address, from| return address if place.between?(from, from + address.bytesize - 1) }
        nil
      end

      # Leaves out the punctuation after an address, the closing brackets that
      # were not opened in it, and an opening one that nothing follows.
      def self.without_trailing(address)
        opened = Hash.new(0)
        length = 0
        address.each_char.with_index(1) do |char, count|
          next if PUNCTUATION.include?(char)

          if (opening = BRACKETS[char])
            next if opened[opening].zero?

            opened[opening] -= 1
          elsif BRACKETS.value?(char)
            opened[char] += 1
            next
          end
          length = count
        end
        address[0, length]
      end

      # The text of a row that can go on in the next one.
      def self.text_of(line) = line.text(0, line.gap? ? line.size - 1 : line.size)

      # The rows above that go on in +row+.
      def self.text_before(screen, row)
        (1..JOINED_ROWS).lazy.map { |distance| screen.line_at(row - distance) }
                        .take_while { |line| line&.wrapped }.map { |line| text_of(line) }.to_a.reverse.join
      end

      # The rows below that +row+ goes on in.
      def self.text_after(screen, row)
        (1..JOINED_ROWS).lazy.take_while { |distance| screen.line_at(row + distance - 1)&.wrapped }
                        .filter_map { |distance| screen.line_at(row + distance) }.map { |line| text_of(line) }.to_a.join
      end

      private_class_method :address_at, :each_part, :last_opening, :without_trailing, :text_of, :text_before,
                           :text_after
    end
  end
end
