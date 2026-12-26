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
      LETTER_OF_A_FLAG = /\A[\u{1F1E6}-\u{1F1FF}]/
      # Marks that are drawn over the letter before them, whatever their width.
      MARK = /[\p{Mn}\p{Me}]/
      INVISIBLE = /\p{Default_Ignorable_Code_Point}/
      # Characters that have nothing to draw: an empty glyph is right for them. The
      # last ones are the empty braille pattern and the null notehead.
      BLANK = /\A[\p{White_Space}\p{Default_Ignorable_Code_Point}\p{Cc}\p{Cn}\uFFF9-\uFFFB\u2800\u{1D159}]/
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

      attr_reader :cell_width, :cell_height, :underline_y, :strike_y, :line_thickness, :mask_atlas, :color_atlas,
                  :generation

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
        @cell_width = [face.advance("0".ord).to_f.round, 1].max
        measure_height(face.metrics)
        # Fonts made of pictures can be much smaller than what was asked for.
        @line_thickness = ([@size, face.pixel_size].min / 14.0).round.clamp(1, @cell_height)
        place_lines
        @boxes = BoxDrawing.new(@cell_width, @cell_height)
      end

      # The letters are in the middle of the cell. Their line has the height that the font asks for.
      def measure_height(metrics)
        letters = metrics[:ascender] - metrics[:descender]
        natural = [metrics[:height], letters].max
        @cell_height = [(natural * @line_height).ceil, 1].max
        @natural_height = [natural.ceil, 1].max
        @baseline, natural_baseline = [@cell_height, @natural_height].map do |height|
          (((height - letters) / 2) + metrics[:ascender]).round
        end
        @line_top = @baseline - natural_baseline
      end

      def place_lines
        lowest = @cell_height - @line_thickness
        @underline_y = (@baseline + @line_thickness).clamp(0, lowest)
        @strike_y = (@line_top + ((@natural_height - @line_thickness) * 11 / 20)).clamp(0, lowest)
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
          return [italic, imitation(BOLD, italic)] if italic

          bold = open_face(@sources[BOLD])
          return [bold, imitation(ITALIC, bold)] if bold
        end

        regular = open_face(@sources[REGULAR]) or raise NotFound, "cannot read #{@sources[REGULAR].path}"
        [regular, imitation(variant, regular)]
      end

      # The only face of a family can be a bold one.
      def imitation(variant, face)
        { bold: variant.anybits?(BOLD) && !face.bold?, italic: variant.anybits?(ITALIC) && !face.italic? }
      end

      def face_for(forms, variant, except)
        face_with(forms, variant, except) { |face, letter| face.covers?(letter) } || variant_face(variant)
      end

      # Better the letter from another font than without its mark. +forms+ are
      # different ways to write the same text (see forms_of). The block tells
      # whether a face has the letter. Returns nil when none has it.
      def face_with(forms, variant, except)
        find_face(variant, except) do |face|
          forms.any? { |codes| codes.all? { |code| face.covers?(code) } && yield(face, codes.first) }
        end || find_face(variant, except) { |face| forms.any? { |codes| yield(face, codes.first) } }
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
        [face, imitation(variant, face)] if face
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
        pictures.any? ? pictures : load_letters(text, forms, variant, emoji)
      end

      # Few fonts have the letters that make a flag, but all have those of the alphabet.
      def load_letters(text, forms, variant, except)
        face, imitation = face_for(forms, variant, except)
        if text.match?(LETTER_OF_A_FLAG) && !face.covers?(forms.first.first)
          letters = text.tr("\u{1F1E6}-\u{1F1FF}", "A-Z")
          return load_letters(letters, forms_of(letters), variant, except)
        end

        return load_text(text, forms, face, imitation) if text.match?(BLANK)

        # Most characters are there, and so are not rendered before. Marks would hide that their letter is missing.
        glyphs = load_text(text, forms, face, imitation) if forms.first.one?
        return glyphs if glyphs&.any?

        other = face_with(forms, variant, except) { |candidate, letter| candidate.draws?(letter) }
        other ? load_text(text, forms, *other) : glyphs || load_text(text, forms, face, imitation)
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
          fit = own?(face) ? {} : fit_text(face, group, cells)
          group.filter_map { |index, x, y| place_glyph(face, index, imitation, x:, y:, **fit) }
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
        return {} if boxes.empty?

        room = [cells, 1].max * @cell_width
        left, width, top, height = bounds(boxes)
        # Marks may be higher than the line, but no single glyph.
        too_high = boxes.any? { |*, size| size > line_room * TOLERANCE }
        scale = too_high || width > room * TOLERANCE ? [room / width.to_f, line_room / height.to_f, 1].min : 1
        left *= scale
        # A mark without a letter has no cell of its own.
        shift = cells.zero? ? 0 : left.clamp(0, [room - (width * scale), 0].max) - left
        { scale:, shift:, drop: too_high ? drop(top * scale, height * scale) : 0 }
      end

      def bounds(boxes)
        left = boxes.map(&:first).min
        top = boxes.map { |_, _, start| start }.max
        [left, boxes.map { |start, width| start + width }.max - left,
         top, top - boxes.map { |_, _, start, height| start - height }.min]
      end

      # The height for a character: all of the cell, or more when the lines are close to each other on purpose.
      def line_room = [@cell_height, @natural_height].max

      # How far a character has to move down to stay in its line. +top+ is its distance from the baseline.
      def drop(top, height)
        start = @baseline - top
        highest = [@line_top, 0].min
        start.clamp(highest, [highest + line_room - height, highest].max) - start
      end

      # The visible codepoints of a text, as they are and composed: a font can
      # have a letter with its mark, but not the mark.
      def forms_of(text)
        return [text.codepoints] if text.length == 1

        visible = text.gsub(INVISIBLE, "")
        [visible.codepoints, visible.unicode_normalize(:nfc).codepoints].uniq
      end

      # The glyphs of a cluster and their positions in pixels. HarfBuzz joins
      # emoji sequences and positions marks. Without it, marks are drawn on top
      # of the letter before them. Leaves out missing marks.
      def parts_of(text, forms, face)
        shaped = face.shape(text)
        unless shaped
          codes = forms.max_by { |form| form.count { |code| face.covers?(code) }.fdiv(form.size) }
          return overlay(face, codes.select { |code| face.covers?(code) })
        end

        pen = 0
        shaped.filter_map do |item|
          x = (pen + item.offset_x) / 64.0
          pen += item.advance
          [item.index, x, item.offset_y / 64.0] unless item.index == MISSING
        end
      end

      # Marks without a width of their own are made to follow their letter.
      def overlay(face, codes)
        letter = pen = 0
        codes.map do |code|
          index = face.glyph_index(code)
          advance = face.advance_of(index)
          next [index, pen, 0] if advance.zero?
          next [index, letter, 0] if code.chr(Encoding::UTF_8).match?(MARK)

          letter = pen
          pen += advance
          [index, letter, 0]
        end
      end

      def load_ligature(text, variant)
        face, imitation = variant_face(variant)
        shaped = face.shape(text) or return
        return if shaped.any? { |item| item.index == MISSING } # Another font can have the character.
        return if shaped.map(&:index) == text.codepoints.map { |code| face.glyph_index(code) }

        aligned = shaped.size == text.length
        shaped.each_with_index.filter_map do |item, index|
          cell = aligned ? index : item.cluster
          x = (cell * @cell_width) + (item.offset_x / 64.0)
          place_glyph(face, item.index, imitation, x:, y: item.offset_y / 64.0)
        end
      end

      def place_glyph(face, index, imitation, x: 0, y: 0, scale: 1, shift: 0, drop: 0)
        bitmap = face.render(index, **imitation)
        return if bitmap.nil? || bitmap.empty?

        small = scale < 1 ? bitmap.fit(bitmap.width * scale, bitmap.height * scale) : bitmap
        place(small, (((x + bitmap.left) * scale) + shift).round,
              (@baseline - ((bitmap.top + y) * scale) + drop).round)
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
