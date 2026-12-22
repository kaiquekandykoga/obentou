# frozen_string_literal: true

module Obentou
  module Input
    # Finds the address under the mouse. A program can put any address behind
    # any text, so only the kinds that a browser handles are accepted.
    module LinkFinder
      SAFE = %r{\A(?:https?|ftp)://|\Amailto:}i
      ADDRESS = %r{(?:https?|ftp)://[^\s<>"'`]+}i
      TRAILING = /[.,;:!?)\]}]+\z/
      # In each direction: a program can write one line without an end.
      JOINED_ROWS = 32

      # +x+ and +y+ are visible cells.
      def self.find(screen, x, y)
        row = screen.viewport_top + y
        line = screen.line_at(row) or return
        link = line.styles[x]&.link
        return link[SAFE] && link if link

        before = text_before(screen, row)
        address_at(before + line.text + text_after(screen, row), before.length + line.text(0, x + 1).length - 1)
      end

      def self.address_at(text, index)
        offset = 0
        while (match = ADDRESS.match(text, offset))
          address = match[0].sub(TRAILING, "")
          return address if index.between?(match.begin(0), match.begin(0) + address.length - 1)

          offset = match.end(0)
        end
      end

      # The rows above that go on in +row+.
      def self.text_before(screen, row)
        (1..JOINED_ROWS).lazy.map { |distance| screen.line_at(row - distance) }
                        .take_while { |line| line&.wrapped }.map(&:text).to_a.reverse.join
      end

      # The rows below that +row+ goes on in.
      def self.text_after(screen, row)
        (1..JOINED_ROWS).lazy.take_while { |distance| screen.line_at(row + distance - 1)&.wrapped }
                        .filter_map { |distance| screen.line_at(row + distance)&.text }.to_a.join
      end

      private_class_method :address_at, :text_before, :text_after
    end
  end
end
