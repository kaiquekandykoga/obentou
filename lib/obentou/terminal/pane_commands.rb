# frozen_string_literal: true

require_relative "pane_command"

module Obentou
  class Terminal
    # tmux shows its panes on the alternate screen and keeps OSC 133 for itself. So
    # our shell scripts tell the commands of a pane through its passthrough:
    # "OSC 8133 ; C ; pane ; text ; directory" and "OSC 8133 ; D ; pane ; status",
    # where the text and the directory are percent-encoded.
    module PaneCommands
      PANE_COMMAND_LIMIT = 100
      # As in $TMUX_PANE.
      PANE = /\A%\d{1,9}\z/
      # Bytes of a text or a directory, and of a whole sequence, whose bytes can all
      # be encoded.
      PANE_TEXT_LIMIT = 4096
      PANE_SEQUENCE_LIMIT = 2 * 3 * (PANE_TEXT_LIMIT + 16)

      # Oldest first. Each pane has at most one that runs.
      def pane_commands = @pane_commands.dup

      private

      # Only what the program itself writes counts.
      def mark_pane_command(text)
        return if text.bytesize > PANE_SEQUENCE_LIMIT || !@active_parser.equal?(@parser)

        kind, pane, *details = text.split(";", 5)
        return unless pane&.match?(PANE)

        case kind
        when "C" then start_pane_command(pane, *details.first(2))
        when "D" then finish_pane_command(pane, details.first)
        end
      end

      def start_pane_command(pane, text = "", cwd = "")
        text = decode_pane_text(text)&.gsub(/(?:[[:space:]]|\p{Cc})*\p{Cc}(?:[[:space:]]|\p{Cc})*/, " ")&.strip
        cwd = decode_pane_text(cwd)
        cwd = nil if cwd&.match?(/\p{Cc}/)
        command = PaneCommand.new(pane:, text:, cwd:, started_at: @clock.call, started_on: @calendar.call)
        @pane_commands.delete(running_pane_command(pane))
        @pane_commands << command
        @pane_commands.shift if @pane_commands.size > PANE_COMMAND_LIMIT
        emit(:command_started, command)
      end

      def finish_pane_command(pane, status)
        command = running_pane_command(pane) or return
        command.finish(@clock.call, (status.to_i if status&.match?(ShellIntegration::EXIT_STATUS)))
        emit(:command_finished, command)
      end

      def running_pane_command(pane) = @pane_commands.find { |command| command.running? && command.pane == pane }

      # Half of a command would mislead, so a text that is too long is unknown, like
      # one that is malformed.
      def decode_pane_text(text)
        text = decode_uri(text)
        text unless text.nil? || text.empty? || text.bytesize > PANE_TEXT_LIMIT
      end
    end
  end
end
