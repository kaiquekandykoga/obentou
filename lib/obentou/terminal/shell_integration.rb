# frozen_string_literal: true

module Obentou
  class Terminal
    # Shells mark their prompts and the output of commands with OSC 133.
    module ShellIntegration
      # Continuations, prompts at the right and secondary prompts.
      OTHER_PROMPTS = %w[k=c k=r k=s].freeze
      LINE_CLICKS = %w[cl=line cl=m cl=v cl=w].freeze
      # Takes the place of parameters in the cache of styles.
      PROMPT_STYLES = :prompt
      INPUT_TEXT = "cmdline_url="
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

      # What the user typed, in one line, or with its line breaks when the +lines+
      # matter. This and the output are read from the primary screen, and nil when
      # they are not there any more.
      def text_of(command, lines: false) = @primary.input_text(command, lines:)

      # What the command wrote, or what is left of it.
      def output_of(command) = @primary.output_text(command)

      private

      # Only what the program itself writes on the primary screen counts.
      def mark_command(text)
        return if alternate? || !@active_parser.equal?(@parser)

        kind, *options = text.byteslice(0, Parser::SEQUENCE_LIMIT).scrub("").split(";")
        case kind
        when "A" then options.intersect?(OTHER_PROMPTS) ? switch_prompt_style(true) : begin_prompt(options)
        when "B" then @style.prompt? ? switch_prompt_style(false) : @screen.begin_input
        when "C" then begin_output(options)
        when "D" then finish_command(options.first)
        end
      end

      def begin_prompt(options)
        switch_prompt_style(false)
        remove_progress
        click = if options.include?("click_events=1") then :events
                elsif options.intersect?(LINE_CLICKS) then :line
                end
        @screen.begin_prompt(@clock.call, click:)
      end

      # fish 4.1 and 4.2 do not mark the input, but send its text here.
      def begin_output(options)
        switch_prompt_style(false)
        text = options.find { |option| option.start_with?(INPUT_TEXT) }
        text &&= decode_uri(text.delete_prefix(INPUT_TEXT))
        @screen.find_input(text) if text
        command = @screen.begin_output(@clock.call, date: @calendar.call, cwd: @cwd)
        emit(:command_started, command) if command
      end

      def finish_command(status)
        switch_prompt_style(false)
        remove_progress
        command = @screen.finish_command(@clock.call) or return
        return unless command.output

        command.exit_status = status.to_i if status&.match?(EXIT_STATUS)
        emit(:command_finished, command)
      end

      # Text between the marks of a secondary prompt is no part of what the user
      # types. Its style says so, because the text stays among the typed one.
      def switch_prompt_style(enabled)
        return if @style.prompt? == enabled

        previous = @style
        change_style(PROMPT_STYLES) { previous.in_prompt(enabled) }
        # The style from before a prompt has to come back as the same object.
        @style_cache[PROMPT_STYLES][@style] ||= previous
      end
    end
  end
end
