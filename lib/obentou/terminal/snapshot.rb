# frozen_string_literal: true

require_relative "line_writer"

module Obentou
  class Terminal
    # Turns what the terminal shows into text, and such text into what another one
    # shows, so that a window can look as it did when it was closed.
    module Snapshot
      # Text with colors and links, and the only control characters that it needs for
      # them and for the breaks between its lines. Every line of the +history+ ends
      # with a break, unless it goes on in the +screen+.
      Contents = Data.define(:history, :screen)

      # What #contents can write. Anything else in a file is not from there, and has
      # no business in a terminal that is about to run a shell.
      KNOWN_TEXT = /[^\p{Cc}]+|\r\n|\e\[[\d:;]*m|\e\]8;[^;\p{Cc}]*;[^\p{Cc}]*\e\\/
      private_constant :KNOWN_TEXT

      # Has at most +limit+ rows of the history. Without the +prompt+, the text ends
      # before the one that a shell shows now, as the next shell prints its own.
      def contents(limit:, prompt: true)
        older = @primary.history.size
        rows = @primary.history + @primary.lines
        stop = prompt || alternate? ? older + used_rows : prompt_row(rows)
        above = [older, stop].min
        writer = LineWriter.new(rows.first(stop))
        Contents.new(history: writer.write([above - limit, 0].max...above),
                     screen: screen_contents(writer.write(above...stop)))
      end

      # Shows the text of #contents. No program may have written anything yet.
      def restore(history, screen)
        shown = @screen
        @screen = page = Screen.new(cols:, rows:, history_limit: @primary.history_limit).extend(Screen::Page)
        screen = known_text(screen)
        display(known_text(history))
        display("\r\n") if screen.empty? && page.position != [0, page.y]
        page.turn(wide: starts_wide?(screen))
        display("#{screen}\r\n") unless screen.empty?
        @primary.show_page(page)
      ensure
        @screen = shown
      end

      private

      # The rows of the grid without the empty ones at the end. The cursor can be on
      # one of them, but would leave one more each time that a window opens again.
      def used_rows = (@primary.lines.rindex { |line| !line.empty? } || -1) + 1

      # Where the prompt begins in +rows+, which are those of the history and the grid.
      # Without a mark of the shell, only the line with the cursor is known to be one.
      def prompt_row(rows)
        row = @primary.history.size + @primary.y
        marked = marked_prompt_row
        return [marked, 0].max if marked && marked <= row

        row -= 1 while row.positive? && rows[row - 1].wrapped
        row
      end

      # Negative when the history has lost it.
      def marked_prompt_row
        return if last_command.nil? || last_command.output || last_command.finish

        last_command.prompt[0] - @primary.base + @primary.history.size
      end

      # The user saw the alternate screen last. The next terminal has no program that
      # could draw it again, so it becomes text after that of the primary one.
      def screen_contents(primary)
        primary = without_last_break(primary)
        return primary unless alternate?

        lines = @alternate.lines
        size = lines.rindex { |line| !line.empty? }.to_i + 1
        shown = without_last_break(LineWriter.new(lines).write(0...size))
        [primary, shown].reject(&:empty?).join("\r\n")
      end

      def without_last_break(text) = text.delete_suffix("\r\n")

      def known_text(text)
        text = to_utf8(text)
        text = text.dup.force_encoding(Encoding::UTF_8).scrub if text.encoding == Encoding::BINARY
        text.scan(KNOWN_TEXT).join
      end

      # Whether the first character is too wide for one cell.
      def starts_wide?(text)
        first = text[/\A(?:\e\[[\d:;]*m|\e\]8;[^\e]*\e\\)*+([^\p{Cc}]{1,#{Line::CODEPOINT_LIMIT}})/o, 1]
        first ? Width.of(Width.each_cluster(first).first) == 2 : false
      end
    end
  end
end
