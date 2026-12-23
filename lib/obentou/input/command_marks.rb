# frozen_string_literal: true

module Obentou
  module Input
    # What is shown beside the prompts of finished commands.
    module CommandMarks
      # Seconds. Nobody waits for the others.
      LONG = 1

      class << self
        # The visible ones as [row, :failed or :succeeded].
        def marks(screen)
          visible(screen).map { |command| [row(command, screen), command.failed? ? :failed : :succeeded] }
        end

        # What is worth knowing about them, where the row has room for it at the
        # right, as [row, column, text, :note].
        def notes(screen)
          visible(screen).filter_map do |command|
            text = note(command)
            column = screen.cols - text.length
            line = screen.line_at(command.prompt[0])
            [row(command, screen), column, text, :note] if !text.empty? && room?(line, column - 1)
          end
        end

        def duration(seconds)
          seconds = seconds.to_f
          return "#{seconds.round(1)}s" if seconds.round(1) < 60

          minutes, seconds = seconds.round(1).to_i.divmod(60)
          minutes < 60 ? "#{minutes}m #{seconds}s" : "#{minutes / 60}h #{minutes % 60}m"
        end

        private

        def row(command, screen) = command.prompt[0] - screen.viewport_top

        # Commands are in the order of their rows. An unknown status is no news.
        def visible(screen)
          commands = screen.commands
          top = screen.viewport_top
          first = commands.bsearch_index { |command| command.prompt[0] >= top } or return []
          count = commands[first..].index { |command| command.prompt[0] >= top + screen.rows }
          commands[first, count || commands.size].select { |command| command.exit_status && command.finish }
        end

        def note(command)
          failure = "exit #{command.exit_status}" if command.failed?
          time = duration(command.duration) if command.duration&.>=(LONG)
          [failure, time].compact.join("  ")
        end

        def room?(line, column)
          column >= 0 && line.chars[column..].all?(Line::BLANK) && line.styles[column..].none?(&:decorated?)
        end
      end
    end
  end
end
