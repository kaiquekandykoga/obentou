# frozen_string_literal: true

require "zlib"

module Obentou
  # Inline images: decoders, storage and the parts of the escape protocols
  # that do not depend on the terminal.
  module Graphics
    class DecodeError < Error; end

    MAX_SIDE = 16_384
    MAX_PIXELS = 64 * 1024 * 1024

    def self.check_size!(width, height)
      return if width.between?(1, MAX_SIDE) && height.between?(1, MAX_SIDE) && width * height <= MAX_PIXELS

      raise DecodeError, "unsupported image size: #{width}x#{height}"
    end

    # Decompresses +data+, but never to more than +limit+ bytes.
    def self.inflate(data, limit:)
      output = "".b
      inflater = Zlib::Inflate.new
      inflater.inflate(data) do |part|
        output << part
        raise DecodeError, "too much compressed data" if output.bytesize > limit
      end
      output
    rescue Zlib::Error => e
      raise DecodeError, "damaged compressed data: #{e.message}"
    ensure
      inflater&.reset
      inflater&.close
    end
  end
end

require_relative "graphics/image"
require_relative "graphics/placement"
require_relative "graphics/store"
require_relative "graphics/png"
require_relative "graphics/gif"
require_relative "graphics/sixel"
require_relative "graphics/decoder"
require_relative "graphics/kitty_command"
