# frozen_string_literal: true

module Obentou
  class Screen
    # The commands of a shell. Like images, they stay on their text.
    #
    # Prompts are in the order of their rows, and no position of a command is
    # after the prompt of the next one. So those on the screen are the last ones.
    module Commands
      # Oldest first: those whose prompt is on the screen or in the history.
      attr_reader :commands
      # The newest one, also after its prompt has gone.
      attr_reader :last_command

      # A new prompt replaces the commands at its row and below. It also ends a
      # command whose shell has not told its end.
      def begin_prompt(time, click: nil)
        finish_command(time)
        prompt = absolute_position
        @commands.pop while @commands.any? && @commands.last.prompt[0] >= prompt[0]
        @commands.last&.move { |position| (position <=> prompt).positive? ? prompt : position }
        @commands << @last_command = Command.new(prompt, click:)
      end

      def begin_input
        return if @last_command.nil? || @last_command.input || @last_command.output || @last_command.finish

        @last_command.input = absolute_position
      end

      def begin_output(time)
        return if @last_command.nil? || @last_command.output || @last_command.finish

        @last_command.output = absolute_position
        @last_command.started_at = time
      end

      # Returns the command, or nil when there is none to finish.
      def finish_command(time)
        return if @last_command.nil? || @last_command.finish

        @last_command.finish = absolute_position
        @last_command.finished_at = time
        @last_command
      end

      # The text from one position up to, but without, another one. Wrapped lines
      # are joined. nil when the text is not in the history any more.
      def text_between(from, to)
        return unless from && to && line_at(from[0])

        last = [to[0], @base + @rows].min
        (from[0]..last).map do |row|
          line = line_at(row) or next ""
          first = row == from[0] ? from[1] : 0
          stop = row == to[0] ? to[1] : line.size
          stop = line.size - 1 if line.gap? && stop >= line.size
          text = line.text(first, [stop - first, 0].max)
          next text.rstrip if row == last

          line.wrapped ? text : "#{text.rstrip}\n"
        end.join.chomp
      end

      private

      def absolute_position = [@base + @y, next_x]

      # The rows from +from+ to the lower margin move. A command goes with its
      # prompt; other positions move to the edge of what is left of the text.
      def move_commands(from, count)
        first = @base + from
        last = @base + @bottom
        lost = []
        each_command_after(first) do |command|
          row = command.prompt[0]
          lost << command if row.between?(first, last) && !(row + count).between?(first, last)
          command.move { |position| move_position(position, first, last, count) }
        end
        lost.each { |command| (index = @commands.rindex(command)) && @commands.delete_at(index) }
      end

      def move_position(position, first, last, count)
        row, column = position
        return position unless row.between?(first, last)

        row += count
        return [first, 0] if row < first

        row > last ? [last + 1, 0] : [row, column]
      end

      # The rows below the scroll region stay on the screen while those in it go
      # to the history.
      def push_commands(count)
        below = @base + @bottom
        each_command_after(below) do |command|
          command.move { |row, column| [row > below ? row + count : row, column] }
        end
      end

      # The commands that can have a position at +row+ or below. The newest one can
      # have lost its prompt.
      def each_command_after(row)
        yield @last_command unless @commands.last.equal?(@last_command)
        @commands.reverse_each do |command|
          above = command.prompt[0] < row
          yield command
          break if above
        end
      end

      # Looks only at the oldest ones, because this can run for every line.
      def drop_lost_commands
        first = @base - @history.size
        @commands.shift while @commands.any? && @commands.first.prompt[0] < first
      end

      def relocate_commands(reflow, first)
        return unless @last_command

        commands = @commands.last.equal?(@last_command) ? @commands : [*@commands, @last_command]
        commands.each do |command|
          command.move do |position|
            row, column = position
            next position if row < first

            row, column = reflow.locate(row - first, column)
            [first + row, column]
          end
        end
      end

      # Only the +rows+ of the screen stay, and they move to the top. They belong
      # to the newest command, even if its prompt has more rows.
      def keep_command(rows)
        return unless @last_command

        first = @base + rows.begin
        kept = @commands.last.equal?(@last_command) && @last_command.prompt[0] <= @base + rows.end
        @commands.clear
        @commands << @last_command if kept
        @last_command.move { |row, column| row < first ? [@base, 0] : [row - rows.begin, column] }
      end
    end
  end
end
