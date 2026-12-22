# frozen_string_literal: true

module Obentou
  module Input
    # Finds the address under the mouse. A program can put any address behind
    # any text, so only the kinds that a browser handles are accepted.
    module LinkFinder
      SAFE = %r{\A(?:https?|ftp)://|\Amailto:}i
      ADDRESS = %r{(?:https?|ftp)://[^\s<>"'`]+}i
      TRAILING = /[.,;:!?)\]}]+\z/

      # +x+ and +y+ are visible cells.
      def self.find(screen, x, y)
        line = screen.visible_lines[y] or return
        link = line.styles[x]&.link
        return link[SAFE] && link if link

        index = line.text(0, x + 1).length - 1
        text = line.text
        offset = 0
        while (match = ADDRESS.match(text, offset))
          address = match[0].sub(TRAILING, "")
          return address if index.between?(match.begin(0), match.begin(0) + address.length - 1)

          offset = match.end(0)
        end
      end
    end
  end
end
