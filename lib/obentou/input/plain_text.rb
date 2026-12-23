# frozen_string_literal: true

module Obentou
  module Input
    # Makes text that comes from scripts and programs fit for one row.
    module PlainText
      # Characters. No row is so long.
      LIMIT = 300

      class << self
        # The text of any value in one line, without control characters.
        def line(value, limit: LIMIT)
          to_utf8(value.to_s)[0, limit].gsub(/[[:cntrl:]]+/, " ").strip
        end

        def first_line(value) = line(to_utf8(value.to_s)[/\A[^\r\n]*/])

        private

        def to_utf8(text)
          return text if text.encoding == Encoding::UTF_8 && text.valid_encoding?
          return text.dup.force_encoding(Encoding::UTF_8).scrub if
            [Encoding::BINARY, Encoding::US_ASCII, Encoding::UTF_8].include?(text.encoding)

          text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
        rescue EncodingError # Ruby has names for some encodings that it cannot convert.
          text.dup.force_encoding(Encoding::UTF_8).scrub
        end
      end
    end
  end
end
