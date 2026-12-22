# frozen_string_literal: true

require_relative "c_functions"

module Obentou
  module Native
    # HarfBuzz is optional. It joins ligatures and complex emoji.
    module HarfBuzz
      include CFunctions

      LIBRARY = Library.new("harfbuzz", linux: "libharfbuzz.so.0", package: "harfbuzz")
      RECORD_SIZE = 20

      FUNCTIONS = {
        create_font: ["hb_ft_font_create_referenced", [POINTER], POINTER],
        set_load_flags: ["hb_ft_font_set_load_flags", [POINTER, INT]],
        destroy_font: ["hb_font_destroy", [POINTER]],
        create_buffer: ["hb_buffer_create", [], POINTER],
        destroy_buffer: ["hb_buffer_destroy", [POINTER]],
        add_utf8: ["hb_buffer_add_utf8", [POINTER, POINTER, INT, UINT, INT]],
        guess_segment_properties: ["hb_buffer_guess_segment_properties", [POINTER]],
        shape_buffer: ["hb_shape", [POINTER, POINTER, POINTER, UINT]],
        buffer_length: ["hb_buffer_get_length", [POINTER], UINT],
        glyph_infos: ["hb_buffer_get_glyph_infos", [POINTER, POINTER], POINTER],
        glyph_positions: ["hb_buffer_get_glyph_positions", [POINTER, POINTER], POINTER]
      }.freeze

      # +cluster+ is the byte offset of the text that made the glyph. Distances
      # are in 1/64 pixels.
      Shaped = Data.define(:index, :cluster, :advance, :offset_x, :offset_y)

      class << self
        # Returns false when the library is not installed.
        def load
          return @loaded unless @loaded.nil?

          handle = LIBRARY.open
          FUNCTIONS.each { |name, (symbol, arguments, result)| attach(name, handle[symbol], arguments, result || VOID) }
          @loaded = true
        rescue MissingLibrary, Fiddle::DLError
          @loaded = false
        end

        def shape(font, text)
          buffer = create_buffer
          add_utf8(buffer, text, text.bytesize, 0, text.bytesize)
          guess_segment_properties(buffer)
          shape_buffer(font, buffer, nil, 0)
          read_glyphs(buffer, buffer_length(buffer))
        ensure
          destroy_buffer(buffer) if buffer
        end

        private

        def read_glyphs(buffer, count)
          return [] if count.zero?

          infos = glyph_infos(buffer, nil)[0, count * RECORD_SIZE]
          positions = glyph_positions(buffer, nil)[0, count * RECORD_SIZE]
          Array.new(count) do |index|
            glyph, _, cluster = infos.unpack("L3", offset: index * RECORD_SIZE)
            advance, _, offset_x, offset_y = positions.unpack("l4", offset: index * RECORD_SIZE)
            Shaped.new(index: glyph, cluster:, advance:, offset_x:, offset_y:)
          end
        end
      end
    end
  end
end
