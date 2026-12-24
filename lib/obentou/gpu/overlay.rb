# frozen_string_literal: true

require_relative "contrast"
require_relative "text"
require_relative "window_rows"

module Obentou
  module Gpu
    # Builds what lies over the cells: matches of a search, labels, marks,
    # the progress and the rows of the window. All of it comes as pieces: [y, rectangles].
    class Overlay
      include Contrast

      # The backgrounds of matches, for windows that are dark or light.
      HIGHLIGHTS = {
        dark: { match: 0x5E4B12, current: 0xFFA033 }.freeze,
        light: { match: 0xFFE68A, current: 0xFF9A2E }.freeze
      }.freeze
      HINT = 0xFFD75E
      NOTE_AMOUNT = 0.45
      BOLD = Style::DEFAULT.with(flags: Style::BOLD)

      # Lower, because 3 would change the colors of ordinary text in the built-in themes.
      LEAST_CONTRAST_OF_SELECTED_TEXT = 2

      PROGRESS_COLORS = { error: 1, paused: 3 }.freeze
      # How much is seen of the part of the line that is not done yet, of 255.
      REST_ALPHA = 64
      # How long the moving piece takes from one side to the other, in milliseconds.
      CROSSING = 1000
      # The piece is a part of this size of the line.
      PIECE = 4
      FRAME = 33

      def initialize(fonts, palette, builder)
        @fonts = fonts
        @palette = palette
        @builder = builder
        @text = Text.new(fonts, palette, builder)
        @window_rows = WindowRows.new(fonts, palette, builder, @text)
      end

      # Milliseconds until something has moved, or nil.
      def next_frame_in(view) = (FRAME if view.progress&.first == :indeterminate)

      # The backgrounds of matches, for under the text.
      def highlights(lines, view)
        width = @fonts.cell_width
        each_highlight(lines, view).map do |row, _, columns, color|
          [row * @fonts.cell_height, @builder.rectangle(columns.begin * width, 0, columns.size * width,
                                                        @fonts.cell_height, color)]
        end
      end

      # Programs choose any color for their text. What cannot be read on a match
      # is drawn once more, in another color.
      def highlighted_text(lines, view)
        each_highlight(lines, view).flat_map do |row, line, columns, color|
          legible = Hash.new { |known, text| known[text] = contrast(text, color) >= LEAST_CONTRAST }
          columns.filter_map do |column|
            style = line.styles[column]
            next if blank?(line, column) || legible[@builder.colors(style).first]

            [row * @fonts.cell_height, cell(line, column, color)]
          end
        end
      end

      # The same for text on the selection. Where a match lies over it, only the
      # match counts.
      def selected_text(lines, view)
        return [] if view.selection.empty?

        color = color_on_selection
        legible = legible_styles
        matches = each_highlight(lines, view).group_by(&:first)
        view.selection.each_with_object([]) do |(row, column, count), pieces|
          line, columns = visible_part(lines, row, column, count)
          next unless line

          without_matches(columns, matches[row]).each do |part|
            @builder.each_run(line, part) do |first, size, style|
              quads = selected_run(line, first, first + size, color) unless legible[style]
              pieces << [row * @fonts.cell_height, quads] if quads
            end
          end
        end
      end

      # Everything that lies over the text.
      def build(view, cols, rows)
        pieces = marks(view, rows) + labels(view, cols, rows)
        pieces << progress(view) if view.progress
        pieces.concat(@window_rows.build(view, cols, rows))
      end

      # Text that is not finished, at the cursor of the terminal.
      def preedit(text, column, cols) = @text.preedit(text, column, cols)

      private

      def color_on_selection = legible(@palette.foreground, @palette.selection)

      # Whether text in a style can stay as it is on the selection. Cells share
      # their styles, so identity is enough, and faster than comparing them.
      def legible_styles
        Hash.new do |known, style|
          known[style] = style.hidden? || contrast(@builder.colors(style).first, @palette.selection) >=
                                          LEAST_CONTRAST_OF_SELECTED_TEXT
        end.compare_by_identity
      end

      # Cells of one style, up to column +stop+. Returns nil when all of them are blank.
      def selected_run(line, first, stop, color)
        first = (first...stop).find { |column| !blank?(line, column) } or return
        width = @fonts.cell_width
        @builder.rectangle(first * width, 0, (stop - first) * width, @fonts.cell_height, @palette.selection) +
          @builder.run_text(line, first, stop - first, color)
      end

      # The parts of the columns that are not in a match.
      def without_matches(columns, matches)
        return [columns] unless matches

        rest = columns.to_a - matches.flat_map { |_, _, matched| matched.to_a }
        rest.slice_when { |one, other| other > one + 1 }.map { |part| part.first...(part.last + 1) }
      end

      # -- Matches ---------------------------------------------------------

      # The visible ones, as [row, line, columns, color].
      def each_highlight(lines, view)
        return [] if view.highlights.empty?

        colors = HIGHLIGHTS[dark?(@palette.background) ? :dark : :light]
        view.highlights.filter_map do |row, column, count, kind|
          line, columns = visible_part(lines, row, column, count)
          [row, line, columns, colors.fetch(kind)] if line
        end
      end

      # The line and those of the columns that it has, or nil. Wide characters
      # are part of it as a whole.
      def visible_part(lines, row, column, count)
        line = lines[row] unless row.negative?
        return unless line

        first = [column, 0].max
        stop = [column + count, line.size].min
        return unless first < stop

        first -= 1 if first.positive? && line.spacer?(first)
        stop += 1 if line.spacer?(stop)
        [line, first...stop]
      end

      # The second half of a wide character is drawn with the first one.
      def blank?(line, column)
        line.spacer?(column) || (line.chars[column] == Line::BLANK && !line.styles[column].decorated?)
      end

      def cell(line, column, color)
        width = @fonts.cell_width * (line.spacer?(column + 1) ? 2 : 1)
        x = column * @fonts.cell_width
        @builder.rectangle(x, 0, width, @fonts.cell_height, color) +
          @builder.cell_text(line.chars[column], line.styles[column], text_on(color), x, width)
      end

      # -- Labels ----------------------------------------------------------

      def labels(view, cols, rows)
        view.labels.filter_map do |row, column, text, kind|
          next unless row.between?(0, rows - 1) && column < cols

          quads = label(@text.clean(text).each_grapheme_cluster, column, cols, kind)
          [row * @fonts.cell_height, quads] if quads
        end
      end

      def label(clusters, column, cols, kind)
        color, background, style = label_colors(kind)
        quads, stop = @text.characters(clusters, column, cols, color, style:)
        first = [column, 0].max
        return if stop <= first

        width = @fonts.cell_width
        @builder.rectangle(first * width, 0, (stop - first) * width, @fonts.cell_height, background) + quads
      end

      def label_colors(kind)
        return [DARK_TEXT, HINT, BOLD] if kind == :hint

        [Color.blend(@palette.foreground, @palette.background, NOTE_AMOUNT), @palette.background, Style::DEFAULT]
      end

      # -- Marks and progress ----------------------------------------------

      def marks(view, rows)
        return [] unless view.padding.positive?

        width = (@fonts.line_thickness * 2).clamp(1, view.padding)
        x = ((view.padding - width) / 2) - view.padding
        view.marks.filter_map do |row, kind|
          next unless row.between?(0, rows - 1)

          color = @palette[kind == :failed ? 1 : 2]
          [row * @fonts.cell_height, @builder.rectangle(x, 0, width, @fonts.cell_height, color)]
        end
      end

      def progress(view)
        state, percent = view.progress
        color = PROGRESS_COLORS.key?(state) ? @palette[PROGRESS_COLORS[state]] : progress_color
        width = view.width * (percent || 100).clamp(0, 100) / 100
        x = 0
        x, width = moving_piece(view) if state == :indeterminate
        height = [@fonts.line_thickness * 2, 2].max
        edge = -view.padding
        [edge, @builder.rectangle(edge, 0, view.width, height, color, REST_ALPHA) +
          @builder.rectangle(edge + x, 0, width, height, color)]
      end

      # A cursor in the color of the window cannot be seen.
      def progress_color = @palette.cursor == @palette.background ? @palette[4] : @palette.cursor

      # Goes to the right side and back.
      def moving_piece(view)
        phase = view.time % (CROSSING * 2)
        phase = (CROSSING * 2) - phase if phase > CROSSING
        width = view.width / PIECE
        [(view.width - width) * phase / CROSSING, width]
      end
    end
  end
end
