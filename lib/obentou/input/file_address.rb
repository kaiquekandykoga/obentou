# frozen_string_literal: true

module Obentou
  module Input
    # Reads addresses of files, such as "file:///etc/hosts". One can have the
    # number of a line, or the name of a part of a page, after it.
    module FileAddress
      LETTER = /[^[:space:]<>"'`\\:?#()\[\]{}#{LinkFinder::ENDINGS}]/
      # A bracket belongs to an address when it is closed in it.
      PATTERN = %r{
        (?<!\p{Alnum})file://(?<host>[^/[:space:]<>"'`\\]*+)
        (?<path>/(?:#{LETTER}|\(#{LETTER}*+\)|\[#{LETTER}*+\]|\{#{LETTER}*+\})*+)
        (?<place>:\d+(?::\d+)?)?(?:[?\#]#{LETTER}*+)?
      }xi
      # After an address. The dots of "/a/.." belong to it.
      PUNCTUATION = %r{(?<![./#{LinkFinder::PUNCTUATION}])[#{LinkFinder::PUNCTUATION}]+\z}

      # Returns the path, with the number of the line, or nil when the file is on
      # another computer. Some bytes are written as codes, and those can be a line
      # break too, or no text.
      def self.path(address)
        host, path, place = address.match(PATTERN).values_at(:host, :path, :place)
        return unless host.empty? || host.casecmp?("localhost")

        path = path.sub(PUNCTUATION, "") unless place
        path = path.b.gsub(/%\h\h/) { |code| code[1..].hex.chr }.force_encoding(Encoding::UTF_8)
        "#{path}#{place}" unless path == "/" || !path.valid_encoding? || path.match?(/\p{Cc}/)
      end
    end
  end
end
