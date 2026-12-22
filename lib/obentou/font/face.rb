# frozen_string_literal: true

module Obentou
  module Font
    # One face of a font file at a fixed pixel size.
    class Face
      LOAD_FLAGS = Native::FreeType::LOAD_COLOR | Native::FreeType::LOAD_TARGET_LIGHT
      Records = Native::FreeType::Records

      attr_reader :source, :record

      # Yields every face of a file, and closes it afterwards.
      def self.each_in(path)
        count = 1
        index = 0
        while index < count
          face = load(Source.new(path:, index:)) or return
          count = face.record.num_faces
          yield face
          face.close
          index += 1
        end
      end

      # Returns nil when the file cannot be used.
      def self.load(source, pixel_size: nil)
        pointer = Native::FreeType.load.open_face(source.path, source.index) or return
        new(source, pointer).tap { |face| face.resize(pixel_size) if pixel_size }
      end

      def initialize(source, pointer)
        @source = source
        @pointer = pointer
        @record = Records::FaceRecord.new(pointer)
        @indexes = {}
      end

      def close
        Native::HarfBuzz.destroy_font(@shaper) if @shaper
        Native::FreeType.done_face(@pointer)
      end

      def family = @record.family_name.to_s.force_encoding(Encoding::UTF_8).scrub
      def style_name = @record.style_name.to_s.force_encoding(Encoding::UTF_8).scrub
      def bold? = @record.style_flags.anybits?(Native::FreeType::STYLE_BOLD)
      def italic? = @record.style_flags.anybits?(Native::FreeType::STYLE_ITALIC)
      def scalable? = @record.face_flags.anybits?(Native::FreeType::FACE_SCALABLE)

      # Fonts made of pictures come in a few sizes only: take the closest one.
      def resize(pixels)
        return Native::FreeType.set_pixel_sizes(@pointer, 0, pixels) if scalable?

        size = Records::StrikeRecord.size
        heights = Array.new(@record.num_fixed_sizes) do |index|
          Records::StrikeRecord.new(@record.available_sizes + (index * size)).height
        end
        best = heights.each_index.min_by { |index| [heights[index] < pixels ? 1 : 0, (heights[index] - pixels).abs] }
        Native::FreeType.select_size(@pointer, best) if best
      end

      # Distances in pixels, as floats.
      def metrics
        size = Records::SizeRecord.new(@record.size)
        { ascender: size.ascender / 64.0, descender: size.descender / 64.0, height: size.height / 64.0 }
      end

      def advance(codepoint)
        return unless Native::FreeType.load_glyph(@pointer, glyph_index(codepoint), LOAD_FLAGS).zero?

        slot.linear_advance / 65_536.0
      end

      def glyph_index(codepoint) = @indexes[codepoint] ||= Native::FreeType.char_index(@pointer, codepoint)
      def covers?(codepoint) = glyph_index(codepoint).positive?

      # +bold+ and +italic+ imitate a style that the font does not have.
      def render(index, bold: false, italic: false)
        return unless Native::FreeType.load_glyph(@pointer, index, LOAD_FLAGS).zero?

        Native::FreeType.embolden(@record.glyph) if bold
        Native::FreeType.slant(@record.glyph) if italic
        return unless Native::FreeType.render_glyph(@record.glyph, Native::FreeType::RENDER_NORMAL).zero?

        read_bitmap(slot)
      end

      # Returns nil when HarfBuzz is not available.
      def shape(text)
        return unless Native::HarfBuzz.load

        @shaper ||= Native::HarfBuzz.create_font(@pointer).tap do |font|
          Native::HarfBuzz.set_load_flags(font, LOAD_FLAGS)
        end
        Native::HarfBuzz.shape(@shaper, text)
      end

      private

      def slot = Records::SlotRecord.new(@record.glyph)

      def read_bitmap(slot)
        bitmap = slot.bitmap
        color = bitmap.pixel_mode == Native::FreeType::PIXEL_BGRA
        return unless color || bitmap.pixel_mode == Native::FreeType::PIXEL_GRAY

        width = bitmap.columns
        height = bitmap.rows
        pixels = if width.zero? || height.zero?
                   ""
                 else
                   read_rows(bitmap, width * (color ? 4 : 1), height)
                 end
        pixels = swap_red_and_blue(pixels) if color
        Bitmap.new(width:, height:, left: slot.left, top: slot.top, pixels:, color:)
      end

      def read_rows(bitmap, stride, height)
        bytes = bitmap.buffer[0, bitmap.pitch * height]
        return bytes if bitmap.pitch == stride

        Array.new(height) { |y| bytes.byteslice(y * bitmap.pitch, stride) }.join
      end

      def swap_red_and_blue(pixels)
        pixels.unpack("V*").map { |pixel| (pixel & 0xFF00FF00) | ((pixel & 0xFF) << 16) | ((pixel >> 16) & 0xFF) }
              .pack("V*")
      end
    end
  end
end
