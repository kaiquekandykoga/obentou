# frozen_string_literal: true

module Obentou
  # Decides what is worth a notification of the desktop.
  class Alerts
    # Characters of a command, and rows of the screen that they are looked for in.
    COMMAND_LIMIT = 80
    COMMAND_ROWS = 4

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

    # The input can be much longer, for example after pasting.
    def text_of(command)
      return "A command" unless command.input && command.output

      stop = [command.output, [command.input[0] + COMMAND_ROWS, 0]].min
      text = @app.terminal.screen.text_between(command.input, stop).to_s.gsub(/[[:cntrl:][:space:]]+/, " ").strip
      return "A command" if text.empty?

      text.length > COMMAND_LIMIT ? "#{text[0, COMMAND_LIMIT - 1]}…" : text
    end
  end
end
