# frozen_string_literal: true

module Obentou
  module Input
    # What the command palette offers: the commands of scripts, all actions, and
    # what was run before. The value of each entry is what choosing it does.
    class CommandPalette
      # So many of the newest commands are read from the history.
      LOOKS = 1000
      RUN_BEFORE = "run before"

      def initialize(app)
        @app = app
      end

      def entries = scripts + actions + history

      private

      def scripts
        @app.config.commands.map do |name, block|
          ListDialog::Entry.new(text: name, value: -> { @app.run_action(block, "command") })
        end
      end

      def actions
        (Api::ACTIONS - [:command_palette]).map do |action|
          ListDialog::Entry.new(text: action.to_s.tr("_", " ").capitalize, note: keys_of(action),
                                value: -> { @app.run_action(action) })
        end
      end

      def keys_of(action)
        presses = @app.config.bindings.select { |_, bound| bound == action }.keys
        presses.join(", ") if presses.any?
      end

      # Any program can write what looks like a command. So the text is only put
      # at the prompt, and the user decides.
      def history
        terminal = @app.terminal
        known = Api::Command.known(terminal).last(LOOKS).reverse.to_h { |command| [command, terminal.text_of(command)] }
        known.reject { |_, text| text.nil? || text.empty? }.uniq(&:last).map do |command, text|
          ListDialog::Entry.new(text:, note: RUN_BEFORE, value: -> { @app.api.paste(with_lines(command, text)) })
        end
      end

      # The command as it was typed. But a line break would run what is before it,
      # unless the program knows what is pasted. And other text can be there by now.
      def with_lines(command, text)
        return text unless @app.terminal.mode?(:bracketed_paste)

        lines = @app.terminal.text_of(command, lines: true)
        lines&.split == text.split ? lines : text
      end
    end
  end
end
