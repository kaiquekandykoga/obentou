# frozen_string_literal: true

require "fiddle/import"
require_relative "c_functions"

module Obentou
  module Native
    # SDL2_image is optional. It adds JPEG, WebP and other formats.
    module SdlImage
      include CFunctions

      LIBRARY = Library.new("SDL2_image", linux: "libSDL2_image-2.0.so.0", package: "sdl2_image")
      RGBA32 = [1].pack("S").getbyte(0) == 1 ? 0x16762004 : 0x16462004

      module Records
        extend Fiddle::Importer

        SurfaceRecord = struct ["unsigned int flags", "void *format", "int width", "int height", "int pitch",
                                "void *pixels"]
      end

      class << self
        # Returns false when the library is not installed.
        def load
          return @loaded unless @loaded.nil?

          sdl = Sdl::LIBRARY.open
          handle = LIBRARY.open
          attach(:memory_stream, sdl["SDL_RWFromConstMem"], [POINTER, INT], POINTER)
          attach(:convert, sdl["SDL_ConvertSurfaceFormat"], [POINTER, UINT, UINT], POINTER)
          attach(:free_surface, sdl["SDL_FreeSurface"], [POINTER])
          attach(:load_stream, handle["IMG_Load_RW"], [POINTER, INT], POINTER)
          @loaded = true
        rescue MissingLibrary, Fiddle::DLError
          @loaded = false
        end

        # Returns nil when the format is unknown.
        def decode(data)
          surface = load_stream(memory_stream(data, data.bytesize), 1)
          return if surface.null?

          converted = convert_surface(surface)
          return if converted.null?

          begin
            read_image(converted)
          ensure
            free_surface(converted)
          end
        end

        private

        # Frees the original. The size comes first: a copy needs as much memory again.
        def convert_surface(surface)
          record = Records::SurfaceRecord.new(surface)
          Graphics.check_size!(record.width, record.height)
          convert(surface, RGBA32, 0)
        ensure
          free_surface(surface)
        end

        def read_image(surface)
          record = Records::SurfaceRecord.new(surface)
          stride = record.width * 4
          bytes = record.pixels[0, record.pitch * record.height]
          pixels = if record.pitch == stride then bytes
                   else Array.new(record.height) { |y| bytes.byteslice(y * record.pitch, stride) }.join
                   end
          Graphics::Image.new(width: record.width, height: record.height, channels: 4, pixels:)
        end
      end
    end
  end
end
