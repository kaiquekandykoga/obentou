# frozen_string_literal: true

module Obentou
  # Decides what is worth a notification of the desktop.
  class Alerts
    # Characters of a command.
    COMMAND_LIMIT = 80
    # Rows of a command that is read: more, for example after pasting, take too long.
    COMMAND_ROWS = 500

    def initialize(app, notifier: Notifier.new)
      @app = app
      @notifier = notifier
    end

    # What a script wants to say is always shown.
    def show(title, body) = @notifier.notify(title, body)

    # What a program wants to say.
    def program(title, body)
      show(title, body) if wanted?
    end

    def command_finished(command)
      limit = @app.config.notify_after
      return if limit.nil? || !wanted? || command.duration.nil? || command.duration < limit

      show(text_of(command), result_of(command))
    end

    private

    def wanted?
      case @app.config.notify_when
      when :always then true
      when :unfocused then !@app.focused?
      end
    end

    def result_of(command)
      time = Input::CommandMarks.duration(command.duration)
      command.failed? ? "failed with status #{command.exit_status} after #{time}" : "finished in #{time}"
    end

    def text_of(command)
      text = @app.terminal.text_of(command) unless long?(command)
      return "A command" if text.nil? || text.empty?

      text.length > COMMAND_LIMIT ? "#{text[0, COMMAND_LIMIT - 1]}…" : text
    end

    # The text of a command in a pane of tmux is known already.
    def long?(command)
      return false if command.is_a?(Terminal::PaneCommand)

      command.input && command.output && command.output[0] - command.input[0] > COMMAND_ROWS
    end
  end
end
