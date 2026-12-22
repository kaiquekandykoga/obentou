# frozen_string_literal: true

module Obentou
  module Graphics
    # Recognises image files by their first bytes. PNG and GIF are always
    # available; other formats need a +fallback+, such as SDL2_image.
    module Decoder
      class << self
        # A callable that turns file contents into an Image, or nil.
        attr_accessor :fallback

        def decode(data)
          case data.byteslice(0, 6)&.b
          when /\A\x89PNG/n then Png.decode(data)
          when "GIF87a", "GIF89a" then Gif.decode(data)
          else fallback&.call(data) or raise DecodeError, "unsupported image format"
          end
        end
      end
    end
  end
end
