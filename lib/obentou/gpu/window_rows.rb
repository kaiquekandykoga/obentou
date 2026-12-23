# frozen_string_literal: true

require_relative "contrast"

module Obentou
  module Gpu
    # Builds the rows that go across the whole window: the list, the bar and the
    # status. Each is a piece: [y, rectangles].
    class WindowRows
      include Contrast

      # How much of the foreground is in the background of a row.
      ITEM_AMOUNT = 0.12
      STATUS_AMOUNT = 0.2
      # How much of the background is in a note. The first that can be read counts.
      NOTE_AMOUNTS = [0.45, 0.3, 0.15].freeze
      # Between the chosen entry and the others.
      LEAST_CONTRAST_OF_CHOSEN = 1.5

      def initialize(fonts, palette, builder, text)
        @fonts = fonts
        @palette = palette
        @builder = builder
        @text = text
      end

      def build(view, cols, rows)
        pieces = list(view, cols, view.bar ? rows - 1 : rows)
        pieces << bar(view, cols, rows - 1) if view.bar
        pieces << status(view, cols, rows) if view.status
        pieces
      end

      private

      def row(view, index, background, quads)
        [index * @fonts.cell_height,
         @builder.rectangle(-view.padding, 0, view.width, @fonts.cell_height, background) + quads]
      end

      # -- The list --------------------------------------------------------

      # Ends above row +stop+.
      def list(view, cols, stop)
        return [] if view.list.empty?

        entries = view.list.last(stop)
        colors = Hash.new { |known, kind| known[kind] = entry_colors(kind) }
        entries.each_with_index.map do |(text, note, kind), index|
          background, *text_colors = colors[kind]
          row(view, stop - entries.size + index, background, entry(text, note, cols, *text_colors))
        end
      end

      def entry(text, note, cols, color, note_color)
        text, note, note_size = share_row(text, note, cols)
        quads = @text.characters(text, 0, cols, color).first
        quads << @text.characters(note, cols - note_size, cols, note_color).first if note
        quads
      end

      # What is visible of the text, and the note with its size. The text is cut
      # for the note, but keeps half of the row: otherwise, there is no note.
      def share_row(text, note, cols)
        visible, size = @text.beginning(text, cols)
        return [visible] if note.nil? || note.empty?

        note, note_size, cut = @text.beginning(note, cols)
        room = cols - note_size - 1
        fits = size <= room
        return [visible] if cut || !(fits || room >= cols / 2.0)

        visible, = @text.beginning(text, room) unless fits
        [visible, note, note_size]
      end

      # Of the row, its text and its note.
      def entry_colors(kind)
        background = shade(ITEM_AMOUNT)
        color = legible(@palette.foreground, background)
        if kind == :chosen
          background = chosen_background(background)
          color = text_on(background)
        end
        [background, color, weaker(color, background)]
      end

      # Programs can give the first one any color.
      def chosen_background(item)
        [@palette[4], @palette.foreground].find { |color| contrast(color, item) >= LEAST_CONTRAST_OF_CHOSEN } ||
          text_on(item)
      end

      def weaker(color, background)
        NOTE_AMOUNTS.each do |amount|
          weaker = Color.blend(color, background, amount)
          return weaker if contrast(weaker, background) >= LEAST_CONTRAST
        end
        color
      end

      def shade(amount) = Color.blend(@palette.background, @palette.foreground, amount)

      # -- The status ------------------------------------------------------

      def status(view, cols, index)
        background = shade(STATUS_AMOUNT)
        text, = @text.beginning(view.status, cols)
        row(view, index, background, @text.characters(text, 0, cols, legible(@palette.foreground, background)).first)
      end

      # -- The bar ---------------------------------------------------------

      def bar(view, cols, index)
        text, cursor = view.bar
        clusters = @text.clean(text).each_grapheme_cluster.to_a
        size = clusters.sum { |cluster| Width.of(cluster) }
        cursor ||= size if view.preedit
        start = -hidden_columns(size, cursor&.clamp(0, size), view.preedit, cols)
        color = @palette.background
        background = @palette.foreground
        quads = @text.characters(clusters, start, cols, color).first
        if view.preedit
          quads << @text.preedit(view.preedit, start + cursor, cols, foreground: color, background:, line: color)
        elsif cursor
          quads << bar_cursor(start + cursor.clamp(0, size), color)
        end
        row(view, index, background, quads)
      end

      # How much of the text is cut off on the left. The end is visible, with
      # room for what is at the cursor, unless the cursor would not be.
      def hidden_columns(size, cursor, preedit, cols)
        return [size - cols, 0].max unless cursor

        room = preedit ? preedit.each_grapheme_cluster.sum { |cluster| Width.of(cluster) } : 1
        ([size, cursor + room].max - cols).clamp(0, cursor)
      end

      def bar_cursor(column, color)
        @builder.rectangle(column * @fonts.cell_width, 0, bar_cursor_width, @fonts.cell_height, color)
      end

      def bar_cursor_width = [@fonts.line_thickness * 2, @fonts.cell_width / 2].min.clamp(1..)
    end
  end
end
