# frozen_string_literal: true

module Obentou
  module Input
    # Reads addresses of files, such as "file:///etc/hosts". One can have the
    # number of a line, or the name of a part of a page, after it.
    module FileAddress
      LETTER = /(?!#{LinkFinder::JOINT})[^[:space:]<>"'`\\:?#()\[\]{}#{LinkFinder::ENDINGS}]/
      # A bracket belongs to an address when it is closed in it.
      ADDRESS = lambda do |letter|
        %r{
          file://(?<host>[^/[:space:]<>"'`\\]*+)
          (?<path>/(?:#{letter}|\(#{letter}*+\)|\[#{letter}*+\]|\{#{letter}*+\})*+)
          (?<place>:\d+(?::\d+)?)?(?:[?\#]#{letter}*+)?
        }xi
      end
      # After an apostrophe, the next one is the end.
      PATTERN = /(?<=')#{ADDRESS.call(LETTER)}|
                 (?<![\p{Alnum}'])#{ADDRESS.call(/#{LETTER}|#{LinkFinder::APOSTROPHE}/)}/x
      # Nothing but an address, as in a hyperlink: every sign belongs to it.
      WHOLE = %r{\Afile://(?<host>[^/]*+)(?<path>/[^?\#]*+)}i
      # After an address. The dots of "/a/.." belong to it.
      PUNCTUATION = %r{(?<![./#{LinkFinder::PUNCTUATION}])[#{LinkFinder::PUNCTUATION}]+\z}

      # Made at the start of the program, as the name of a computer can change.
      LOCAL_HOST = LocalHost.new

      # Returns the path of an address in a text, with the number of the line, or
      # nil when the file is on another computer.
      def self.path(address, local_host: LOCAL_HOST)
        host, path, place = address.match(PATTERN).values_at(:host, :path, :place)
        return unless local?(host, local_host)

        path = decode(place ? path : path.sub(PUNCTUATION, ""))
        "#{path}#{place}" if path
      end

      # Returns the path of a hyperlink, or nil when it is not one to a file of this
      # computer.
      def self.path_of_link(link, local_host: LOCAL_HOST)
        host, path = link.match(WHOLE)&.values_at(:host, :path)
        decode(path) if path && local?(host, local_host)
      end

      def self.local?(host, local_host)
        host.empty? || host.casecmp?("localhost") || local_host.call(host)
      end

      # Some bytes are written as codes, and those can be a line break too, or no text.
      def self.decode(path)
        path = path.b.gsub(/%\h\h/) { |code| code[1..].hex.chr }.force_encoding(Encoding::UTF_8)
        path unless path == "/" || !path.valid_encoding? || path.match?(/\p{Cc}/)
      end

      private_class_method :local?, :decode
    end
  end
end
