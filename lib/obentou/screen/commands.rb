# frozen_string_literal: true

require_relative "input_finder"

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
        @last_command.input = absolute_position if awaits_input?
      end

      # For shells that do not tell where the input begins, but what it is. Only
      # its place is kept, and nothing when it cannot be found.
      def find_input(text)
        return unless awaits_input?

        from = [@last_command.prompt, [@base - @history.size, 0]].max
        @last_command.input = InputFinder.new(self, from, absolute_position).find(text)
      end

      # Returns the command, or nil when there is none to begin.
      def begin_output(time, date: nil, cwd: nil)
        return if @last_command.nil? || @last_command.output || @last_command.finish

        @last_command.output = absolute_position
        @last_command.started_at = time
        @last_command.started_on = date
        @last_command.cwd = cwd
        @last_command
      end

      # Returns the command, or nil when there is none to finish.
      def finish_command(time)
        return if @last_command.nil? || @last_command.finish

        @last_command.finish = absolute_position
        @last_command.finished_at = time
        @last_command
      end

      # What the user typed, in one line, or in as many +lines+ as it had. Half of
      # it would mislead, so it is nil when its beginning is gone.
      def input_text(command, lines: false)
        return if command.input.nil? || command.output.nil? || command.input_cut? || !keeps?(command)
        return if (command.output <=> command.input).negative?

        text = join_rows(command.input, command.output, &:typed_text) or return
        text = lines ? text.gsub(/[^\n]+/) { |line| without_controls(line).rstrip } : without_controls(text)
        text.strip
      end

      # What is left of the text that the command wrote, up to the cursor while it
      # runs. nil when nothing is left, or when the cursor went back before it.
      def output_text(command)
        return if command.output.nil? || !keeps?(command)

        oldest = [@base - @history.size, 0]
        start = [command.output, oldest].max
        stop = command.finish || absolute_position
        cut = command.output_cut? || command.output[0] < oldest[0]
        order = stop <=> start
        text_between(start, stop) unless order.negative? || (cut && order.zero?)
      end

      # The text from one position up to, but without, another one. Wrapped lines
      # are joined. nil when the text is not in the history any more.
      def text_between(from, to) = join_rows(from, to, &:text)

      private

      # The block reads cells of a line.
      def join_rows(from, to)
        return unless from && to && line_at(from[0])

        last = [to[0], @base + @rows].min
        (from[0]..last).map do |row|
          line = line_at(row) or next ""
          first = row == from[0] ? from[1] : 0
          stop = row == to[0] ? to[1] : line.size
          stop = line.size - 1 if line.gap? && stop >= line.size
          text = yield(line, first, [stop - first, 0].max)
          next text.rstrip if row == last

          line.wrapped ? text : "#{text.rstrip}\n"
        end.join.chomp
      end

      def awaits_input? = @last_command && !(@last_command.input || @last_command.output || @last_command.finish)

      # White space with a control character in it becomes one blank.
      def without_controls(text)
        text.gsub(/(?:[[:space:]]|\p{Cc})+/) { |blank| blank.match?(/\p{Cc}/) ? " " : blank }
      end

      def absolute_position = [@base + @y, next_x]

      # The positions of other commands are not updated any more. More than one
      # prompt can be in a row after lines were rewrapped.
      def keeps?(command)
        return true if command.equal?(@last_command)

        row = command.prompt[0]
        index = @commands.bsearch_index { |known| known.prompt[0] >= row } or return false
        index += 1 until (known = @commands[index]).nil? || known.equal?(command) || known.prompt[0] > row
        command.equal?(known)
      end

      # The rows from +from+ to the lower margin move. A command goes with its
      # prompt; other positions move to the edge of what is left of the text.
      def move_commands(from, count)
        first = @base + from
        last = @base + @bottom
        deleted = count.negative? ? first...(first - count) : (last - count + 1)..last
        lost = []
        each_command_after(first) do |command|
          lost << command if deleted.cover?(command.prompt[0])
          command.cut(deleted)
          command.move { |position| move_position(position, first, last, count) }
        end
        forget_commands(lost)
      end

      # The rows from +from+ to +to+ of the screen are blank now. Shells do that to
      # their own prompt and input before they print them again, so a command that
      # has not begun stays as it is.
      def erase_commands(from, to)
        rows = (@base + from)..(@base + to)
        cursor = absolute_position
        lost = []
        each_command_after(rows.begin) do |command|
          next unless command.output || command.finish

          lost << command if rows.cover?(command.prompt[0])
          command.erase(rows, cursor)
        end
        forget_commands(lost)
      end

      def forget_commands(lost)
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

      # More text can come between the cursor and the positions of a command that has
      # not finished. So those at the cursor stay there, and the others on their side.
      def relocate_commands(reflow, first, cols)
        return unless @last_command

        cursor = absolute_position
        new_cursor = relocate_cursor(reflow, first, cols)
        commands = @commands.last.equal?(@last_command) ? @commands : [*@commands, @last_command]
        commands.each do |command|
          finished = command.finish
          command.move do |position|
            row, column = position
            next position if row < first

            row, column = reflow.locate(row - first, column)
            next [first + row, column] if finished

            relocated = [first + row, [column, cols].min]
            order = position <=> cursor
            order.zero? || (relocated <=> new_cursor) == -order ? new_cursor : relocated
          end
        end
      end

      # Without automatic wrapping, no wrap can be pending at the cursor.
      def relocate_cursor(reflow, first, cols)
        row, column = reflow.locate(@base + @y - first, next_x)
        column = limit_column(column, reflow.lines[row], cols)
        [first + row, @autowrap ? column : [column, cols - 1].min]
      end

      # The rows from +stop+ on are lost when the screen gets smaller. Other text
      # can come there later.
      def cut_commands(stop)
        return unless @last_command

        @commands.pop while @commands.any? && @commands.last.prompt[0] >= stop
        [*@commands.last(1), @last_command].each do |command|
          command.cut(stop..)
          command.move { |position| position[0] >= stop ? [stop, 0] : position }
        end
      end

      # Only the +rows+ of the screen stay, and they move to the top. They belong
      # to the newest command, even if its prompt has more rows.
      def keep_command(rows)
        return unless @last_command

        first = @base + rows.begin
        last = @base + rows.end
        kept = @commands.last.equal?(@last_command) && @last_command.prompt[0] <= last
        @commands.clear
        @commands << @last_command if kept
        @last_command.cut(...first)
        @last_command.cut((last + 1)..)
        @last_command.move do |row, column|
          next [@base, 0] if row < first

          row > last ? [@base + rows.size, 0] : [row - rows.begin, column]
        end
      end
    end
  end
end
