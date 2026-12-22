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
      # How many characters to remember, for each variant. Those that draw nothing never fill the atlas.
      GLYPH_LIMIT = 16_384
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
        known = @glyphs[variant]
        known[char] || begin
          known.shift if known.size >= GLYPH_LIMIT
          known[char] = all_or([]) { load_glyphs(char, variant) }.freeze
        end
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
        # Fonts made of pictures can be much smaller than what was asked for.
        @line_thickness = ([@size, face.pixel_size].min / 14.0).round.clamp(1, @cell_height)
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
      def face_for(forms, variant, except)
        find_face(variant, except) { |face| forms.any? { |codes| codes.all? { |code| face.covers?(code) } } } ||
          find_face(variant, except) { |face| forms.any? { |codes| face.covers?(codes.first) } } ||
          variant_face(variant)
      end

      # The emoji font, for texts that ask for it.
      def emoji_face(text, forms)
        face = open_face(emoji_source) if text.match?(EMOJI)
        face if face&.covers?(forms.first.first)
      end

      # Returns the first face that the block accepts, or nil. Fallbacks are only
      # looked for and opened when needed, as both are slow.
      def find_face(variant, except, &accepted)
        main = variant_face(variant)
        return main if accepted.call(main.first)

        face = [open_face(@sources[REGULAR])].compact.find(&accepted) ||
               fallbacks.lazy.filter_map { |source| open_face(source) }.reject { |other| other.equal?(except) }
                        .find(&accepted)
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

        # An emoji font has digits that are empty without a keycap, for example.
        emoji = emoji_face(text, forms)
        pictures = emoji ? load_text(text, forms, emoji, {}) : []
        pictures.any? ? pictures : load_text(text, forms, *face_for(forms, variant, emoji))
      end

      def load_text(text, forms, face, imitation)
        cells = Width.of(text)
        parts = [[face.glyph_index(forms.first.first), 0, 0]]
        parts = parts_of(text, forms, face) if text.length > 1 && forms.any? { |codes| face.covers?(codes.first) }
        pictures, letters = parts.partition { |index, _| face.color? && face.render(index)&.color }
        glyphs = place_pictures(pictures.map { |index, _| face.render(index) }.reject(&:empty?), cells)
        # The parts of an emoji are no letter with its marks: each one has the size of an emoji.
        groups = face.source == emoji_source ? letters.map { |part| [part] } : [letters]
        glyphs + groups.flat_map do |group|
          scale, shift = own?(face) ? [1, 0] : fit_text(face, group, cells)
          group.filter_map { |index, x, y| place_glyph(face, index, imitation, x:, y:, scale:, shift:) }
        end
      end

      # Color glyphs fill their cells. An emoji sequence that the font does not
      # have is several of them, next to each other.
      def place_pictures(pictures, cells)
        return [] if pictures.empty?

        width = [[cells, 1].max * @cell_width / pictures.size, 1].max
        pictures.each_with_index.map do |bitmap, index|
          bitmap = bitmap.fit(width, @cell_height)
          place(bitmap, (index * width) + ((width - bitmap.width) / 2), (@cell_height - bitmap.height) / 2)
        end
      end

      # How to scale and move text from another font, so that it stays in its
      # cells. An imitated style may leave them, as in the main font: it is not
      # part of the size, or italic text would be smaller.
      def fit_text(face, parts, cells)
        boxes = parts.filter_map do |index, x, y|
          bitmap = face.render(index)
          [x + bitmap.left, bitmap.width, bitmap.top + y, bitmap.height] unless bitmap.nil? || bitmap.empty?
        end
        return [1, 0] if boxes.empty?

        room = [cells, 1].max * @cell_width
        left = boxes.map(&:first).min
        width = boxes.map { |start, size| start + size }.max - left
        height = boxes.map { |_, _, top| top }.max - boxes.map { |_, _, top, size| top - size }.min
        scale = width > room * TOLERANCE ? [room / width.to_f, @cell_height / height.to_f, 1].min : 1
        left *= scale
        # A mark without a letter has no cell of its own.
        [scale, cells.zero? ? 0 : left.clamp(0, [room - (width * scale), 0].max) - left]
      end

      # The visible codepoints of a text, as they are and composed: a font can
      # have a letter with its mark, but not the mark.
      def forms_of(text)
        return [text.codepoints] if text.length == 1

        visible = text.gsub(INVISIBLE, "")
        [visible.codepoints, visible.unicode_normalize(:nfc).codepoints].uniq
      end

      # The glyphs of a cluster and their positions in pixels. HarfBuzz joins
      # emoji sequences and positions marks. Without it, the characters are
      # drawn on top of each other. Leaves out missing marks.
      def parts_of(text, forms, face)
        shaped = face.shape(text)
        unless shaped
          codes = forms.max_by { |form| form.count { |code| face.covers?(code) }.fdiv(form.size) }
          return overlay(face, codes.map { |code| face.glyph_index(code) } - [MISSING])
        end

        pen = 0
        shaped.filter_map do |item|
          x = (pen + item.offset_x) / 64.0
          pen += item.advance
          [item.index, x, item.offset_y / 64.0] unless item.index == MISSING
        end
      end

      # Marks without a width of their own are made to follow their letter.
      def overlay(face, indexes)
        pen = 0
        indexes.map do |index|
          advance = face.advance_of(index)
          next [index, pen, 0] if advance.zero?

          pen = advance
          [index, 0, 0]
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
          place_glyph(face, item.index, imitation, x:, y: item.offset_y / 64.0)
        end
      end

      def place_glyph(face, index, imitation, x: 0, y: 0, scale: 1, shift: 0)
        bitmap = face.render(index, **imitation)
        return if bitmap.nil? || bitmap.empty?

        small = scale < 1 ? bitmap.fit(bitmap.width * scale, bitmap.height * scale) : bitmap
        place(small, (((x + bitmap.left) * scale) + shift).round, (@baseline - ((bitmap.top + y) * scale)).round)
      end

      def own?(face) = @sources.include?(face.source)

      def place(bitmap, x, y)
        atlas = bitmap.color ? @color_atlas : @mask_atlas
        u, v = atlas.add(bitmap.width, bitmap.height, bitmap.pixels) || throw(:full)
        Glyph.new(x:, y:, width: bitmap.width, height: bitmap.height, u:, v:, color: bitmap.color)
      end
    end
  end
end
