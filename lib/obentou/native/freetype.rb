# frozen_string_literal: true

require "fiddle/import"
require_relative "c_functions"

module Obentou
  module Native
    # FreeType: opens fonts and turns their glyphs into bitmaps.
    module FreeType
      include CFunctions

      LIBRARY = Library.new("freetype", linux: "libfreetype.so.6", package: "freetype")

      FACE_SCALABLE = 1 << 0
      FACE_FIXED_SIZES = 1 << 1
      FACE_COLOR = 1 << 14
      STYLE_ITALIC = 1 << 0
      STYLE_BOLD = 1 << 1
      LOAD_COLOR = 1 << 20
      LOAD_TARGET_LIGHT = 1 << 16
      RENDER_NORMAL = 0
      PIXEL_MONO = 1
      PIXEL_GRAY = 2
      PIXEL_BGRA = 7

      FUNCTIONS = {
        init: ["FT_Init_FreeType", [POINTER], INT],
        new_face: ["FT_New_Face", [POINTER, POINTER, LONG, POINTER], INT],
        done_face: ["FT_Done_Face", [POINTER], INT],
        set_pixel_sizes: ["FT_Set_Pixel_Sizes", [POINTER, UINT, UINT], INT],
        select_size: ["FT_Select_Size", [POINTER, INT], INT],
        char_index: ["FT_Get_Char_Index", [POINTER, ULONG], UINT],
        load_glyph: ["FT_Load_Glyph", [POINTER, UINT, INT], INT],
        render_glyph: ["FT_Render_Glyph", [POINTER, INT], INT],
        embolden: ["FT_GlyphSlot_Embolden", [POINTER]],
        slant: ["FT_GlyphSlot_Oblique", [POINTER]]
      }.freeze

      # Public parts of FreeType's records. Fiddle computes the offsets, so
      # they are right for the word size of the machine.
      module Records
        extend Fiddle::Importer

        FaceRecord = struct [
          "long num_faces", "long face_index", "long face_flags", "long style_flags", "long num_glyphs",
          "char *family_name", "char *style_name", "int num_fixed_sizes", "void *available_sizes",
          "int num_charmaps", "void *charmaps", "void *generic_data", "void *generic_finalizer",
          "long bbox_left", "long bbox_bottom", "long bbox_right", "long bbox_top", "unsigned short units_per_em",
          "short ascender", "short descender", "short height", "short max_advance_width",
          "short max_advance_height", "short underline_position", "short underline_thickness", "void *glyph",
          "void *size", "void *charmap"
        ]
        SizeRecord = struct [
          "void *face", "void *generic_data", "void *generic_finalizer", "unsigned short x_ppem",
          "unsigned short y_ppem", "long x_scale", "long y_scale", "long ascender", "long descender",
          "long height", "long max_advance"
        ]
        # A record inside a record has its own alignment, so it cannot be
        # written out as plain fields.
        BitmapRecord = struct [
          "unsigned int rows", "unsigned int columns", "int pitch", "void *buffer", "unsigned short num_grays",
          "unsigned char pixel_mode", "unsigned char palette_mode", "void *palette"
        ]
        SlotRecord = struct [
          "void *library", "void *face", "void *next", "unsigned int glyph_index", "void *generic_data",
          "void *generic_finalizer", "long width", "long height", "long bearing_x", "long bearing_y",
          "long advance", "long vertical_bearing_x", "long vertical_bearing_y", "long vertical_advance",
          "long linear_advance", "long linear_vertical_advance", "long advance_x", "long advance_y", "int format",
          { "bitmap" => BitmapRecord }, "int left", "int top"
        ]
        StrikeRecord = struct ["short height", "short width", "long size", "long x_ppem", "long y_ppem"]
      end

      class << self
        def load
          return self if @library

          handle = LIBRARY.open
          FUNCTIONS.each { |name, (symbol, arguments, result)| attach(name, handle[symbol], arguments, result || VOID) }
          @library = read_pointer { |out| init(out) } or raise Error, "FreeType cannot start"
          self
        end

        # Returns nil when the file is not a font that FreeType can read.
        def open_face(path, index) = read_pointer { |out| new_face(@library, path, index, out) }

        private

        def read_pointer
          out = "\0".b * Fiddle::SIZEOF_VOIDP
          Fiddle::Pointer.new(out.unpack1("J")) if yield(out).zero?
        end
      end
    end
  end
end
