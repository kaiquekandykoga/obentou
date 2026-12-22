# frozen_string_literal: true

module Obentou
  module Font
    # Every font of a terminal at one size. Turns characters into glyphs that
    # are ready to draw, and remembers them.
    class Collection
      ATLAS_SIZE = 2048
      # The selectors U+FE0E and U+FE0F ask for the text and the color form. A
      # skin tone asks for the color form too.
      EMOJI = /\A(?:\p{Emoji_Presentation}(?!\uFE0E)|.\uFE0F|\p{Emoji_Modifier_Base}\p{Emoji_Modifier})/
      INVISIBLE = /\p{Default_Ignorable_Code_Point}/
      # The glyph of every font for characters that it does not have: a box.
      MISSING = 0
      # A fallback glyph may be this much wider than its cells before it shrinks.
      TOLERANCE = 1.05
      # How many texts without a ligature to remember, for each variant.
      PLAIN_TEXT_LIMIT = 4096
      # Stands for a decoration that does not fit on the atlas.
      NOTHING = Glyph.new(x: 0, y: 0, width: 0, height: 0, u: 0, v: 0, color: false)

      attr_reader :cell_width, :cell_height, :underline_y, :line_thickness, :mask_atlas, :color_atlas, :generation

      # +size+ is in pixels. +generation+ changes when old glyphs become invalid.
      def initialize(size:, family: nil, line_height: 1.0, ligatures: true, locator: Locator.new,
                     atlas_size: ATLAS_SIZE)
        @size = size
        @line_height = line_height
        @ligatures = ligatures && Native::HarfBuzz.load
        @locator = locator
        @sources = locator.family(family || locator.default_family)
        @faces = {}
        @mask_atlas = Atlas.new(size: atlas_size, channels: 1)
        @color_atlas = Atlas.new(size: atlas_size, channels: 4)
        @generation = 0
        clear_glyphs
        measure
      end

      def ligatures? = @ligatures

      def close
        @faces.each_value { |face| face&.close }
        @faces.clear
      end

      # True when a glyph was left out because the atlas has no room for it.
      def full? = @full

      # Forgets all glyphs, to make room for the ones that are still in use.
      def start_over
        @mask_atlas.clear
        @color_atlas.clear
        clear_glyphs
        @generation += 1
      end

      # +char+ is a codepoint or a string with several of them.
      def glyphs(char, variant)
        @glyphs[variant][char] ||= all_or([]) { load_glyphs(char, variant) }.freeze
      end

      # Returns nil when the font shows the characters of +text+ separately.
      def ligature(text, variant)
        known = @ligature_glyphs[variant][text]
        return known if known
        return if @plain_texts[variant].key?(text)

        glyphs = all_or(nil) { load_ligature(text, variant) }
        return @ligature_glyphs[variant][text] = glyphs.freeze if glyphs

        remember_plain_text(text, variant)
      end

      # A part of an underline (see Decorations).
      def sprite(name)
        @sprites[name] ||= all_or(NOTHING) do
          bitmap = Decorations.new(@cell_width, @line_thickness).draw(name)
          place(bitmap, 0, [@underline_y, @cell_height - bitmap.height].min)
        end
      end

      private

      def measure
        face = variant_face(REGULAR).first
        metrics = face.metrics
        @cell_width = [face.advance("0".ord).to_f.round, 1].max
        natural = [metrics[:height], metrics[:ascender] - metrics[:descender]].max
        @cell_height = [(natural * @line_height).ceil, 1].max
        space = @cell_height - (metrics[:ascender] - metrics[:descender])
        @baseline = ((space / 2) + metrics[:ascender]).round
        @line_thickness = [(@size / 14.0).round, 1].max
        @underline_y = (@baseline + @line_thickness).clamp(0, @cell_height - @line_thickness)
        @boxes = BoxDrawing.new(@cell_width, @cell_height)
      end

      def clear_glyphs
        @glyphs = Array.new(4) { {} }
        @ligature_glyphs = Array.new(4) { {} }
        @plain_texts = Array.new(4) { {} }
        @sprites = {}
        @full = false
      end

      # -- Faces -----------------------------------------------------------

      def open_face(source)
        return unless source

        @faces.fetch(source) { @faces[source] = Face.load(source, pixel_size: @size) }
      end

      # The face for a variant, and the styles that have to be imitated.
      def variant_face(variant)
        exact = open_face(@sources[variant])
        return [exact, {}] if exact

        if variant == BOLD | ITALIC
          italic = open_face(@sources[ITALIC])
          return [italic, imitation(BOLD)] if italic

          bold = open_face(@sources[BOLD])
          return [bold, imitation(ITALIC)] if bold
        end

        regular = open_face(@sources[REGULAR]) or raise NotFound, "cannot read #{@sources[REGULAR].path}"
        [regular, imitation(variant)]
      end

      def imitation(variant) = { bold: variant.anybits?(BOLD), italic: variant.anybits?(ITALIC) }

      # Better the letter from another font than without its mark. +forms+ are
      # different ways to write the same text (see forms_of).
      def face_for(text, forms, variant)
        if text.match?(EMOJI)
          face = open_face(emoji_source)
          return [face, {}] if face&.covers?(forms.first.first)
        end

        find_face(variant) { |face| forms.any? { |codes| codes.all? { |code| face.covers?(code) } } } ||
          find_face(variant) { |face| forms.any? { |codes| face.covers?(codes.first) } } || variant_face(variant)
      end

      # Returns the first face that the block accepts, or nil. Fallbacks are only
      # looked for and opened when needed, as both are slow.
      def find_face(variant, &accepted)
        main = variant_face(variant)
        return main if accepted.call(main.first)

        face = [open_face(@sources[REGULAR])].compact.find(&accepted) ||
               fallbacks.lazy.filter_map { |source| open_face(source) }.find(&accepted)
        [face, imitation(variant)] if face
      end

      # fontconfig can list the emoji font anywhere: text fonts come first.
      def fallbacks
        @fallbacks ||= [*(@locator.fallbacks - [emoji_source]), emoji_source].compact
      end

      # Remembers a missing font too, since looking for it is slow.
      def emoji_source
        return @emoji_source if defined?(@emoji_source)

        @emoji_source = @locator.emoji
      end

      # -- Glyphs ----------------------------------------------------------

      # A program can print any number of different texts: forgets the oldest.
      def remember_plain_text(text, variant)
        texts = @plain_texts[variant]
        texts.shift if texts.size >= PLAIN_TEXT_LIMIT
        texts[text] = true
        nil
      end

      # Part of a character would be wrong: without room for all of its glyphs,
      # returns the replacement.
      def all_or(replacement)
        catch(:full) { return yield }
        @full = true
        replacement
      end

      def load_glyphs(char, variant)
        return [place(@boxes.draw(char), 0, 0)] if char.is_a?(Integer) && BoxDrawing.covers?(char)

        text = char.is_a?(String) ? char : char.chr(Encoding::UTF_8)
        forms = forms_of(text)
        return [] if forms.first.empty?

        face, imitation = face_for(text, forms, variant)
        cells = Width.of(text)
        if text.length > 1 && forms.any? { |codes| face.covers?(codes.first) }
          return load_cluster(text, forms, face, imitation, cells)
        end

        [place_glyph(face, face.glyph_index(forms.first.first), imitation, cells)].compact
      end

      # The visible codepoints of a text, as they are and composed: a font can
      # have a letter with its mark, but not the mark.
      def forms_of(text)
        return [text.codepoints] if text.length == 1

        visible = text.gsub(INVISIBLE, "")
        [visible.codepoints, visible.unicode_normalize(:nfc).codepoints].uniq
      end

      # HarfBuzz joins emoji sequences and positions marks. Without it, the
      # characters are drawn on top of each other. Leaves out missing marks.
      def load_cluster(text, forms, face, imitation, cells)
        shaped = face.shape(text)
        unless shaped
          codes = forms.max_by { |form| form.count { |code| face.covers?(code) }.fdiv(form.size) }
          indexes = codes.map { |code| face.glyph_index(code) } - [MISSING]
          return indexes.filter_map { |index| place_glyph(face, index, imitation, cells) }
        end

        pen = 0
        shaped.filter_map do |item|
          x = (pen + item.offset_x) / 64.0
          pen += item.advance
          next if item.index == MISSING

          place_glyph(face, item.index, imitation, cells, x:, y: item.offset_y / 64.0)
        end
      end

      def load_ligature(text, variant)
        face, imitation = variant_face(variant)
        shaped = face.shape(text) or return
        return if shaped.map(&:index) == text.codepoints.map { |code| face.glyph_index(code) }

        aligned = shaped.size == text.length
        shaped.each_with_index.filter_map do |item, index|
          cell = aligned ? index : item.cluster
          x = (cell * @cell_width) + (item.offset_x / 64.0)
          place_glyph(face, item.index, imitation, nil, x:, y: item.offset_y / 64.0)
        end
      end

      # +cells+ limits the width of glyphs that come from another font.
      def place_glyph(face, index, imitation, cells, x: 0, y: 0)
        bitmap = face.render(index, **imitation)
        return if bitmap.nil? || bitmap.empty?

        room = cells && ([cells, 1].max * @cell_width)
        return place_centered(bitmap.fit(room, @cell_height), room) if bitmap.color && room

        bitmap = shrink(bitmap, room + widening(face, index, imitation, bitmap)) if room && !own?(face)
        place(bitmap, (x + bitmap.left).round, (@baseline - bitmap.top - y).round)
      end

      def own?(face) = @sources.include?(face.source)

      def shrink(bitmap, room) = bitmap.width > room * TOLERANCE ? bitmap.fit(room, @cell_height) : bitmap

      # How much wider an imitated style makes a glyph. It may leave the cell by
      # that, as in the main font: otherwise italic text would be smaller.
      def widening(face, index, imitation, bitmap)
        imitation.value?(true) ? bitmap.width - face.render(index).width : 0
      end

      def place_centered(bitmap, room)
        place(bitmap, (room - bitmap.width) / 2, (@cell_height - bitmap.height) / 2)
      end

      def place(bitmap, x, y)
        atlas = bitmap.color ? @color_atlas : @mask_atlas
        u, v = atlas.add(bitmap.width, bitmap.height, bitmap.pixels) || throw(:full)
        Glyph.new(x:, y:, width: bitmap.width, height: bitmap.height, u:, v:, color: bitmap.color)
      end
    end
  end
end
