# frozen_string_literal: true

module Obentou
  module Gpu
    # The packed rectangles of a row, relative to its top left corner. Rows are
    # kept with their line, so only lines that changed are built again.
    Row = Data.define(:version, :backgrounds, :glyphs, :blinking)

    # Turns the cells of a line into rectangles for the GPU.
    class RowBuilder
      # x, y, width, height; u, v, width, height on the atlas; RGBA; mode.
      FORMAT = "s4S4NL"
      QUAD_SIZE = 24

      SOLID = 0
      MASK = 1
      COLOR = 2
      BLINK = 4

      FAINT_AMOUNT = 0.5
      # The tints of glyphs that have their own colors.
      UNCHANGED = 0xFFFFFFFF
      DIMMED = 0xFFFFFF00 | (FAINT_AMOUNT * 255).round
      LIGATURE = %r{[!#$%&*+\-./:;<=>?@\\^_|~]{2,}}
      PLACEHOLDER = Graphics::Placeholder::CODEPOINT
      PLACEHOLDER_TEXT = Graphics::Placeholder::CHARACTER
      private_constant :PLACEHOLDER, :PLACEHOLDER_TEXT
      SPRITES = { 3 => :curly, 4 => :dotted, 5 => :dashed }.freeze

      def initialize(fonts, palette)
        @fonts = fonts
        @palette = palette
      end

      def build(line, version: nil)
        @backgrounds = []
        @glyphs = []
        @blinking = false
        each_run(line) { |first, count, style| build_run(line, first, count, style) }
        Row.new(version:, backgrounds: pack(@backgrounds), glyphs: pack(@glyphs), blinking: @blinking)
      end

      # Draws one character in the given color, for text that is not finished.
      def character(char, style, color, x)
        @glyphs = []
        @color_tint = color_tint(style)
        add_character(char, variant(style), rgba(color), 0, x)
        pack(@glyphs)
      end

      # Draws what a cell shows in one color, for the cursor on top of it. What
      # leaves the cell is left out: there, it would hide the text itself.
      def cell_text(char, style, color, x, width)
        return "" if style.hidden? || placeholder?(char)

        @glyphs = []
        @color_tint = color_tint(style)
        blink = style.blink? ? BLINK : 0
        add_character(char, variant(style), rgba(color), blink, x) unless [Line::BLANK, Line::SPACER].include?(char)
        if style.decorated?
          add_decorations(x, width / @fonts.cell_width, style.with(underline_color: nil), color, blink)
        end
        clip_glyphs(x, x + width)
        pack(@glyphs)
      end

      # The same for cells next to each other that have one style.
      def run_text(line, first, count, color)
        @glyphs = []
        add_run(line, first, count, line.styles[first].with(underline_color: nil), color)
        clip_glyphs(first * @fonts.cell_width, (first + count) * @fonts.cell_width)
        pack(@glyphs)
      end

      # Yields the first column, the number of cells and the style of neighbours that look the same.
      def each_run(line, columns = 0...line.size)
        styles = line.styles
        first = columns.begin
        stop = columns.end
        while first < stop
          style = styles[first]
          last = first + 1
          last += 1 while last < stop && (styles[last].equal?(style) || styles[last] == style)
          yield first, last - first, style
          first = last
        end
      end

      # The colors of text and of its cell. The background is nil when
      # it is the default one: the window shows it.
      def colors(style)
        foreground = @palette.resolve(style.fg, @palette.foreground)
        background = style.bg && @palette.resolve(style.bg, @palette.background)
        foreground, background = background || @palette.background, foreground if style.inverse?
        foreground = Color.blend(foreground, background || @palette.background, FAINT_AMOUNT) if style.faint?
        [foreground, background]
      end

      # The colors of the cursor on a cell, and of the text in a block cursor. A
      # program or a theme can choose the color that the cell has already.
      def cursor_colors(style)
        foreground, background = colors(style)
        background ||= @palette.background
        cursor = @palette.cursor == background ? foreground : @palette.cursor
        [cursor, @palette.background == cursor ? background : @palette.background]
      end

      def rectangle(x, y, width, height, color, alpha = 255)
        [x, y, width, height, 0, 0, 0, 0, (color << 8) | alpha, SOLID].pack(FORMAT)
      end

      private

      def pack(values) = values.empty? ? "" : values.pack(FORMAT * (values.size / 10))
      def rgba(color) = (color << 8) | 0xFF
      def color_tint(style) = style.faint? ? DIMMED : UNCHANGED
      def variant(style) = (style.flags & Style::BOLD) | ((style.flags & Style::ITALIC) >> 1)

      def build_run(line, first, count, style)
        width = @fonts.cell_width
        foreground, background = colors(style)
        if background
          @backgrounds.push(first * width, 0, count * width, @fonts.cell_height, 0, 0, 0, 0, rgba(background), SOLID)
        end
        return if style.hidden?

        add_run(line, first, count, style, foreground)
        @blinking = true if style.blink? && text?(line.chars, first, count)
      end

      def add_run(line, first, count, style, color)
        blink = style.blink? ? BLINK : 0
        @color_tint = color_tint(style)
        add_text(line.chars, first, count, variant(style), rgba(color), blink)
        return unless style.decorated?
        return add_decorations(first * @fonts.cell_width, count, style, color, blink) unless @placeholders

        each_text(line.chars, first, count) do |start, length|
          add_decorations(start * @fonts.cell_width, length, style, color, blink)
        end
      end

      # Whether an image is shown in place of the character.
      def placeholder?(char)
        char.is_a?(String) ? char.start_with?(PLACEHOLDER_TEXT) : char == PLACEHOLDER
      end

      # Whether the run that was just added has more than placeholders.
      def text?(chars, first, count) = !@placeholders || !chars[first, count].all? { |char| placeholder?(char) }

      # Yields the first column and the number of neighbours that are no placeholders.
      def each_text(chars, first, count)
        stop = first + count
        while first < stop
          last = first
          last += 1 while last < stop && !placeholder?(chars[last])
          yield first, last - first if last > first
          first = last + 1
        end
      end

      # Notes whether there were placeholders, so that other rows need no search for them.
      def add_text(chars, first, count, variant, color, blink)
        @placeholders = false
        width = @fonts.cell_width
        ligatures = find_ligatures(chars, first, count, variant)
        index = first
        last = first + count
        while index < last
          if ligatures && (found = ligatures[index])
            found.last.each { |glyph| add_glyph(glyph, color, blink, index * width) }
            index += found.first
            next
          end

          char = chars[index]
          add_character(char, variant, color, blink, index * width) unless [Line::BLANK, Line::SPACER].include?(char)
          index += 1
        end
      end

      # Returns { first cell => [cell count, glyphs] }, or nil.
      def find_ligatures(chars, first, count, variant)
        return if count < 2 || !@fonts.ligatures?

        text = codepoints(chars[first, count]).pack("U*")
        found = nil
        offset = 0
        while (match = LIGATURE.match(text, offset))
          offset = match.end(0)
          glyphs = @fonts.ligature(match[0], variant) or next
          (found ||= {})[first + match.begin(0)] = [match[0].length, glyphs]
        end
        found
      end

      # A cell with several codepoints is no part of a ligature, but takes its place.
      def codepoints(cells)
        cells.map! { |char| char.is_a?(String) ? Line::SPACER : char } if cells.any?(String)
        cells
      end

      def add_character(char, variant, color, blink, x)
        # The same as placeholder?, without another call for every character.
        return @placeholders = true if char.is_a?(String) ? char.start_with?(PLACEHOLDER_TEXT) : char == PLACEHOLDER

        @fonts.glyphs(char, variant).each { |glyph| add_glyph(glyph, color, blink, x) }
      end

      def add_glyph(glyph, color, blink, x)
        width = glyph.width
        height = glyph.height
        @glyphs.push(x + glyph.x, glyph.y, width, height, glyph.u, glyph.v, width, height,
                     glyph.color ? @color_tint : color, (glyph.color ? COLOR : MASK) | blink)
      end

      # Keeps what is between two edges of the row.
      def clip_glyphs(left, right)
        height = @fonts.cell_height
        @glyphs = @glyphs.each_slice(10).flat_map do |quad|
          x, y, width, tall = quad
          next quad if x >= left && y >= 0 && x + width <= right && y + tall <= height

          clip(quad, left, right, height)
        end
      end

      def clip((x, y, width, height, u, v, _, _, color, mode), left, right, bottom)
        start, stop = [x, x + width].map { |edge| edge.clamp(left, right) }
        top, bottom = [y, y + height].map { |edge| edge.clamp(0, bottom) }
        return [] if start == stop || top == bottom

        width = stop - start
        height = bottom - top
        [start, top, width, height, u + start - x, v + top - y, width, height, color, mode]
      end

      # -- Lines over and under text ---------------------------------------

      def add_decorations(x, count, style, foreground, blink)
        width = count * @fonts.cell_width
        color = rgba(foreground)
        add_underline(x, count, style, foreground, blink)
        add_line(x, 0, width, color, blink) if style.overline?
        add_line(x, @fonts.strike_y, width, color, blink) if style.strike?
      end

      def add_underline(x, count, style, foreground, blink)
        width = count * @fonts.cell_width
        color = rgba(@palette.resolve(style.underline_color, foreground))
        y = @fonts.underline_y
        case style.underline
        when 0 then add_line(x, y, width, color, blink) if style.link
        when 1 then add_line(x, y, width, color, blink)
        when 2
          thickness = @fonts.line_thickness
          y = [y, @fonts.cell_height - (thickness * 3)].min.clamp(0..)
          add_line(x, y, width, color, blink)
          add_line(x, y + (thickness * 2), width, color, blink)
        else
          sprite = @fonts.sprite(SPRITES.fetch(style.underline))
          count.times { |index| add_glyph(sprite, color, blink, x + (index * @fonts.cell_width)) }
        end
      end

      def add_line(x, y, width, color, blink)
        @glyphs.push(x, y, width, @fonts.line_thickness, 0, 0, 0, 0, color, SOLID | blink)
      end
    end
  end
end
