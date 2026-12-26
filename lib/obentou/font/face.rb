# frozen_string_literal: true

module Obentou
  module Font
    # One face of a font file at a fixed pixel size.
    class Face
      LOAD_FLAGS = Native::FreeType::LOAD_COLOR | Native::FreeType::LOAD_TARGET_LIGHT
      # How many characters to remember.
      INDEX_LIMIT = 16_384
      Records = Native::FreeType::Records

      attr_reader :source, :record

      # Yields every face of a file, and closes it afterwards.
      def self.each_in(path)
        count = 1
        index = 0
        while index < count
          with(Source.new(path:, index:)) do |face|
            count = face.record.num_faces
            yield face
          end or return
          index += 1
        end
      end

      # Yields a face and closes it. Returns nil when the file cannot be used.
      def self.with(source)
        face = load(source) or return
        begin
          yield face
          true
        ensure
          face.close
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

      def color? = @record.face_flags.anybits?(Native::FreeType::FACE_COLOR)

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

      # The styles inside of a variable font, such as "Bold". FreeType tells how
      # many there are, and takes their number, in the upper halves of its fields.
      def instances
        Array.new((@record.style_flags >> 16) & 0x7FFF) do |number|
          @source.with(index: (@source.index & 0xFFFF) | ((number + 1) << 16))
        end
      end

      # Distances in pixels, as floats.
      def metrics
        size = Records::SizeRecord.new(@record.size)
        { ascender: size.ascender / 64.0, descender: size.descender / 64.0, height: size.height / 64.0 }
      end

      # The height of the letter M in pixels: what resize asked for, or the closest one that is there.
      def pixel_size = Records::SizeRecord.new(@record.size).y_ppem

      def advance(codepoint)
        return unless Native::FreeType.load_glyph(@pointer, glyph_index(codepoint), LOAD_FLAGS).zero?

        # FreeType fills in the exact advance of outlines only.
        scalable? ? slot.linear_advance / 65_536.0 : slot.advance / 64.0
      end

      # The rounded distance in pixels from a glyph to the next one.
      def advance_of(index)
        Native::FreeType.load_glyph(@pointer, index, LOAD_FLAGS).zero? ? slot.advance / 64.0 : 0.0
      end

      def glyph_index(codepoint)
        @indexes[codepoint] || begin
          @indexes.shift if @indexes.size >= INDEX_LIMIT
          @indexes[codepoint] = Native::FreeType.char_index(@pointer, codepoint)
        end
      end

      def covers?(codepoint) = glyph_index(codepoint).positive?

      # Some fonts have empty glyphs for characters that they do not really have.
      def draws?(codepoint)
        return false unless covers?(codepoint)

        bitmap = render(glyph_index(codepoint))
        !bitmap.nil? && !bitmap.empty?
      end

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

      # Returns nil when the pixels have a format that no font here uses.
      def read_bitmap(slot)
        bitmap = slot.bitmap
        width = bitmap.columns
        color = bitmap.pixel_mode == Native::FreeType::PIXEL_BGRA
        pixels = case bitmap.pixel_mode
                 when Native::FreeType::PIXEL_MONO then expand_bits(read_rows(bitmap, (width + 7) / 8), width)
                 when Native::FreeType::PIXEL_GRAY then read_rows(bitmap, width)
                 when Native::FreeType::PIXEL_BGRA then swap_red_and_blue(read_rows(bitmap, width * 4))
                 end
        return unless pixels

        Bitmap.new(width:, height: bitmap.rows, left: slot.left, top: slot.top, pixels:, color:)
      end

      # Rows can end with unused bytes: leaves them out.
      def read_rows(bitmap, stride)
        return "" if stride.zero? || bitmap.rows.zero?

        bytes = bitmap.buffer[0, bitmap.pitch * bitmap.rows]
        return bytes if bitmap.pitch == stride

        Array.new(bitmap.rows) { |y| bytes.byteslice(y * bitmap.pitch, stride) }.join
      end

      # Turns bits, the highest one first, into coverage. Rows start at a byte.
      def expand_bits(bytes, width)
        return bytes if bytes.empty?

        stride = (width + 7) / 8
        row = "a#{width}x#{(stride * 8) - width}"
        bytes.unpack1("B*").unpack(row * (bytes.bytesize / stride)).join.b.tr("01", "\0\xFF".b)
      end

      def swap_red_and_blue(pixels)
        pixels.unpack("V*").map { |pixel| (pixel & 0xFF00FF00) | ((pixel & 0xFF) << 16) | ((pixel >> 16) & 0xFF) }
              .pack("V*")
      end
    end
  end
end
