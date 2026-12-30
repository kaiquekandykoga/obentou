# frozen_string_literal: true

module Obentou
  module Graphics
    # The text that stands for an image in the kitty graphics protocol. Programs such
    # as tmux move it like any other text, and the image follows. Every cell is one
    # character with up to three diacritics: the row and the column in the image,
    # and the highest byte of its id. The rest of the id is the color of the text.
    # https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders
    module Placeholder
      CODEPOINT = 0x10EEEE
      CHARACTER = CODEPOINT.chr(Encoding::UTF_8).freeze
      # The ids that fit in a color.
      IDS = (1..0xFFFFFF)
      # From rowcolumn-diacritics.txt of kitty. The index of each is its number.
      DIACRITICS = [
        0x305, 0x30D..0x30E, 0x310, 0x312, 0x33D..0x33F, 0x346, 0x34A..0x34C, 0x350..0x352, 0x357, 0x35B,
        0x363..0x36F, 0x483..0x487, 0x592..0x595, 0x597..0x599, 0x59C..0x5A1, 0x5A8..0x5A9, 0x5AB..0x5AC, 0x5AF,
        0x5C4, 0x610..0x617, 0x657..0x65B, 0x65D..0x65E, 0x6D6..0x6DC, 0x6DF..0x6E2, 0x6E4, 0x6E7..0x6E8,
        0x6EB..0x6EC, 0x730, 0x732..0x733, 0x735..0x736, 0x73A, 0x73D, 0x73F..0x741, 0x743, 0x745, 0x747,
        0x749..0x74A, 0x7EB..0x7F1, 0x7F3, 0x816..0x819, 0x81B..0x823, 0x825..0x827, 0x829..0x82D, 0x951,
        0x953..0x954, 0xF82..0xF83, 0xF86..0xF87, 0x135D..0x135F, 0x17DD, 0x193A, 0x1A17, 0x1A75..0x1A7C, 0x1B6B,
        0x1B6D..0x1B73, 0x1CD0..0x1CD2, 0x1CDA..0x1CDB, 0x1CE0, 0x1DC0..0x1DC1, 0x1DC3..0x1DC9, 0x1DCB..0x1DCC,
        0x1DD1..0x1DE6, 0x1DFE, 0x20D0..0x20D1, 0x20D4..0x20D7, 0x20DB..0x20DC, 0x20E1, 0x20E7, 0x20E9, 0x20F0,
        0x2CEF..0x2CF1, 0x2DE0..0x2DFF, 0xA66F, 0xA67C..0xA67D, 0xA6F0..0xA6F1, 0xA8E0..0xA8F1, 0xAAB0,
        0xAAB2..0xAAB3, 0xAAB7..0xAAB8, 0xAABE..0xAABF, 0xAAC1, 0xFE20..0xFE26, 0x10A0F, 0x10A38, 0x1D185..0x1D189,
        0x1D1AA..0x1D1AD, 0x1D242..0x1D244
      ].flat_map { |code| [*code] }.freeze
      NUMBERS = DIACRITICS.each_with_index.to_h.freeze
      private_constant :NUMBERS

      class << self
        # The lines of text that show an image of so many cells. A row without a
        # diacritic of its own is left out, and a column counts from the one before.
        def rows(id:, cols:, rows:)
          raise ArgumentError, "not an id of 24 bits: #{id}" unless IDS.cover?(id)

          columns = Array.new(cols) { |column| DIACRITICS[column] }
          DIACRITICS.first(rows).map do |row|
            "\e[#{color(id)}m#{columns.flat_map { |column| [CODEPOINT, row, *column] }.pack("U*")}\e[39m"
          end
        end

        # The row, the column and the highest byte that a cell of a Line has, as far
        # as they are given, or nil when it is no placeholder.
        def numbers(char)
          return char == CODEPOINT ? [] : nil if char.is_a?(Integer)

          char[1, 3].each_codepoint.map { |code| NUMBERS[code] } if char.start_with?(CHARACTER)
        end

        private

        # A program that knows only 256 colors would change any other one.
        def color(id) = id < 256 ? "38;5;#{id}" : "38;2;#{id >> 16};#{(id >> 8) & 0xFF};#{id & 0xFF}"
      end
    end
  end
end
