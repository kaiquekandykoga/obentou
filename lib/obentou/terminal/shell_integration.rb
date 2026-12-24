# frozen_string_literal: true

module Obentou
  class Terminal
    # Shells mark their prompts and the output of commands with OSC 133.
    module ShellIntegration
      # Continuations, prompts at the right and secondary prompts.
      OTHER_PROMPTS = %w[k=c k=r k=s].freeze
      LINE_CLICKS = %w[cl=line cl=m cl=v cl=w].freeze
      EXIT_STATUS = /\A-?\d{1,10}\z/

      # The newest command, also while the alternate screen is shown or after its
      # prompt has left the history.
      def last_command = @primary.last_command

      # The commands of the primary screen whose output has begun, oldest first.
      # The newest one stays after its prompt has left the history.
      def commands
        known = @primary.commands.select(&:output)
        known << last_command if last_command&.output && !last_command.equal?(known.last)
        known
      end

      # What the user typed, in one line. This and the output are read from the
      # primary screen, and nil when they are not there any more.
      def text_of(command) = @primary.input_text(command)

      # What the command wrote, or what is left of it.
      def output_of(command) = @primary.output_text(command)

      private

      # Only what the program itself writes on the primary screen counts.
      def mark_command(text)
        return if alternate? || !@active_parser.equal?(@parser)

        kind, *options = text.byteslice(0, Parser::SEQUENCE_LIMIT).scrub("").split(";")
        case kind
        when "A" then begin_prompt(options)
        when "B" then @screen.begin_input
        when "C" then begin_output
        when "D" then finish_command(options.first)
        end
      end

      def begin_prompt(options)
        return if options.intersect?(OTHER_PROMPTS)

        remove_progress
        click = if options.include?("click_events=1") then :events
                elsif options.intersect?(LINE_CLICKS) then :line
                end
        @screen.begin_prompt(@clock.call, click:)
      end

      def begin_output
        command = @screen.begin_output(@clock.call, date: @calendar.call, cwd: @cwd)
        emit(:command_started, command) if command
      end

      def finish_command(status)
        remove_progress
        command = @screen.finish_command(@clock.call) or return
        return unless command.output

        command.exit_status = status.to_i if status&.match?(EXIT_STATUS)
        emit(:command_finished, command)
      end
    end
  end
end
