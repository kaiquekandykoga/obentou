# frozen_string_literal: true

module Obentou
  module Input
    # Moves the cursor of a shell to a click in the text that is typed.
    class PromptClick
      # +column+ and +row+ are cells of the screen.
      def initialize(terminal, column, row)
        @terminal = terminal
        @screen = terminal.screen
        # Both halves of a wide character are one place.
        column -= 1 if @screen.lines[row].spacer?(column)
        @target = [@screen.base + row, column]
      end

      # Returns nil when the shell cannot, or does not want to, move there.
      def bytes(encoder)
        command = @screen.commands.last
        return if command.nil? || command.click.nil? || command.output || command.finish

        # A shell that wants the click itself does not have to tell where the input begins.
        @input = command.input || (command.prompt if command.click == :events)
        return if @input.nil? || (@target <=> @input).negative?

        if command.click == :events
          return MouseEncoder.encode(:down, :left, @target[1], @target[0] - @screen.base, tracking: :mouse_click,
                                                                                          sgr: true)
        end

        keys(encoder)
      end

      private

      def keys(encoder)
        x, y = @screen.position
        cursor = [@screen.base + y, x]
        return unless [cursor, @target].all? { |position| in_input?(position) }

        first, last = [cursor, @target].sort
        key = KeyPress.new(key: @target == last ? :right : :left, modifiers: 0)
        count = characters(first, last)
        encoder.encode(key) * count if count.positive?
      end

      # The cell after the last character belongs to it too. All rows but the
      # last one go on in the next.
      def in_input?((row, column))
        return false if ([row, column] <=> @input).negative?
        return false unless (@input[0]...row).all? { |above| @screen.line_at(above)&.wrapped }

        line = @screen.line_at(row)
        first = row == @input[0] ? @input[1] : 0
        !line.nil? && column <= [line.wrapped ? line.size : typed_length(line), first, cursor_column(row)].max
      end

      # The number of cells up to the last one that shows something typed, and not a
      # prompt at the right.
      def typed_length(line)
        length = line.length
        length -= 1 while length.positive? && (line.styles[length - 1].prompt? || blank?(line, length - 1))
        length
      end

      def blank?(line, x) = line.chars[x] == Line::BLANK && line.styles[x].equal?(Style::DEFAULT)

      # Blanks before the cursor can be typed too.
      def cursor_column(row) = row == @screen.base + @screen.y ? @screen.position[0] : 0

      # A cell is a character, unless it is the second half of one or empty
      # because a wide character did not fit.
      def characters(first, last)
        (first[0]..last[0]).sum do |row|
          line = @screen.line_at(row)
          from = row == first[0] ? first[1] : 0
          to = if row == last[0]
                 last[1]
               else
                 line.size - (line.gap? ? 1 : 0)
               end
          to -= 1 if line.spacer?(to)
          (line.chars[from...to] || []).count { |char| char != Line::SPACER }
        end
      end
    end
  end
end
