# frozen_string_literal: true

module Obentou
  module Gpu
    # Lays out text that is in no cell of the terminal. It can come from anywhere.
    class Text
      ELLIPSIS = "…"
      # More than any character needs. What is longer than a row of them is not read.
      BYTES_PER_COLUMN = 32

      def initialize(fonts, palette, builder)
        @fonts = fonts
        @palette = palette
        @builder = builder
      end

      def clean(text) = text.scrub.tr("\u0000-\u001F\u007F-\u009F", " ")

      # Draws the characters that are between the left edge and column +stop+.
      # Returns the rectangles and the column after the last one.
      def characters(clusters, column, stop, color, style: Style::DEFAULT)
        quads = "".b
        clusters.each do |cluster|
          width = Width.of(cluster)
          break if column + width > stop

          char = cluster.length == 1 ? cluster.ord : cluster
          visible = column >= 0 && char != Line::BLANK
          quads << @builder.character(char, style, color, column * @fonts.cell_width) if visible
          column += width
        end
        [quads, column]
      end

      # The characters that fit in +room+ columns, how many of these they take,
      # and whether an ellipsis stands for the rest. Needs room for at least one.
      def beginning(text, room)
        part = text.byteslice(0, room * BYTES_PER_COLUMN).force_encoding(Encoding::UTF_8)
        cut = part.bytesize < text.bytesize
        clusters = []
        size = 0
        clean(part).each_grapheme_cluster do |cluster|
          width = Width.of(cluster)
          break cut = true if size + width > room

          clusters << cluster
          size += width
        end
        return [clusters, size, false] unless cut

        size -= Width.of(clusters.pop) while size >= room
        [clusters << ELLIPSIS, size + 1, true]
      end

      # Text that is not finished. Where it would leave the row, it starts further
      # to the left. Of one that is longer than a row, the end is visible, where
      # the user writes.
      def preedit(text, column, cols, foreground: @palette.foreground, background: @palette.background,
                  line: @palette.cursor)
        clusters = clean(text).each_grapheme_cluster.to_a
        room = cols - clusters.sum { |cluster| Width.of(cluster) }
        room += Width.of(clusters.shift) while room.negative?
        column = column.clamp(0, room)
        x = column * @fonts.cell_width
        width = (cols - room) * @fonts.cell_width
        @builder.rectangle(x, 0, width, @fonts.cell_height, background) +
          @builder.rectangle(x, @fonts.underline_y, width, @fonts.line_thickness, line) +
          characters(clusters, column, cols, foreground).first
      end
    end
  end
end
