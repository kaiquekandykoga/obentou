# frozen_string_literal: true

module Obentou
  # Bindings to system libraries. Nothing here is loaded until it is used, so
  # the emulator core works on machines without a display.
  module Native
    class MissingLibrary < Error; end

    autoload :CoreFoundation, "#{__dir__}/native/core_foundation"
    autoload :Foundation, "#{__dir__}/native/foundation"
    autoload :FreeType, "#{__dir__}/native/freetype"
    autoload :Gl, "#{__dir__}/native/gl"
    autoload :HarfBuzz, "#{__dir__}/native/harfbuzz"
    autoload :Sdl, "#{__dir__}/native/sdl"
    autoload :SdlImage, "#{__dir__}/native/sdl_image"
  end
end

require_relative "native/library"
