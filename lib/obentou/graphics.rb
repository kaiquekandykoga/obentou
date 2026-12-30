# frozen_string_literal: true

require "zlib"

module Obentou
  # Inline images: decoders, storage and the parts of the escape protocols
  # that do not depend on the terminal.
  module Graphics
    class DecodeError < Error; end

    MAX_SIDE = 16_384
    MAX_PIXELS = 64 * 1024 * 1024
    # Ruby needs minutes to read a number with millions of digits, and with this
    # many a number is already above every limit.
    MAX_DIGITS = 9

    def self.check_size!(width, height)
      return if width.between?(1, MAX_SIDE) && height.between?(1, MAX_SIDE) && width * height <= MAX_PIXELS

      raise DecodeError, "unsupported image size: #{width}x#{height}"
    end

    def self.number(digits) = digits.to_s[0, MAX_DIGITS].to_i

    # Decompresses +data+, but never to more than +limit+ bytes. Without
    # +strict+, returns what there is before the end or the damage.
    def self.inflate(data, limit:, strict: true)
      output = "".b
      inflater = Zlib::Inflate.new
      inflater.inflate(data) do |part|
        output << part
        raise DecodeError, "too much compressed data" if output.bytesize > limit
      end
      strict ? output : output << inflater.flush_next_out
    rescue Zlib::Error => e
      raise DecodeError, "damaged compressed data: #{e.message}" if strict

      output << inflater.flush_next_out
    ensure
      inflater&.reset
      inflater&.close
    end
  end
end

require_relative "graphics/image"
require_relative "graphics/placement"
require_relative "graphics/placeholder"
require_relative "graphics/virtual_placement"
require_relative "graphics/virtual_placements"
require_relative "graphics/placeholder_reader"
require_relative "graphics/store"
require_relative "graphics/png"
require_relative "graphics/gif"
require_relative "graphics/sixel"
require_relative "graphics/orientation"
require_relative "graphics/turning"
require_relative "graphics/decoder"
require_relative "graphics/kitty_command"
