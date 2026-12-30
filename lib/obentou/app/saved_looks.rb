# frozen_string_literal: true

module Obentou
  class App
    # Opens the window as the last one was closed. Without a SavedState, nothing is
    # read or written.
    module SavedLooks
      # Restoring takes time while the window opens: up to about 0.2 s for so many rows
      # with usual colors. SavedState limits what has more of them.
      ROWS = 3000
      # Seconds that the shell gets after output to change its directory, and between
      # two questions for it.
      DIRECTORY_DELAY = 0.1
      DIRECTORY_INTERVAL = 1

      private

      # Comes before the program starts, which gets the final size at once. Whatever
      # is wrong with the state, the window opens.
      def restore_state
        return unless @saved_state
        return @saved_state.delete unless @config.restores_session

        state = @saved_state.take or return
        @first_directory = state.directory if started_by_desktop?
        @attached = state.tmux
        restore_size(state)
        @terminal.restore(state.history, state.screen)
        redraw
      rescue StandardError
        fit_grid
      end

      # A configuration that has changed since then decides about the size.
      def restore_size(state)
        settings = SavedState::Settings.of(@config)
        if state.font_size && state.settings&.font_size == settings.font_size
          use_fonts(open_fonts(@config, state.font_size))
          @font_size = state.font_size
        end
        width, height = state.settings == settings ? [state.geometry&.width, state.geometry&.height] : window_size
        @window.geometry = state.geometry.with(width:, height:) if state.geometry
        skip_earlier_sizes
        fit_grid
      end

      # The system still reports the sizes that the window had before, one by one. The
      # text and the program must not go through them. Anything else waits.
      def skip_earlier_sizes
        @early_events = @window.wait_events(0) - [[:resize]]
      end

      def handle_early_events = handle_events(@early_events || [])

      # Who opens the terminal from a shell in another directory wants to be there.
      def started_by_desktop?
        ["/", Dir.home].any? { |directory| File.identical?(directory, ".") }
      rescue ArgumentError
        false # Nobody knows the home of the user.
      end

      # The session is still there. Interrupts and signals end here too.
      def save_state
        return unless @saved_state && @session && !@failed
        return @saved_state.delete unless @config.restores_session

        ask_for_directory
        # The next shell prints its own prompt.
        waits_at_prompt = !@session.closed? && !@session.busy?
        contents = @terminal.contents(limit: ROWS, prompt: !waits_at_prompt)
        @saved_state.write(SavedState::State.new(geometry: @window.geometry, font_size: @font_size,
                                                 settings: SavedState::Settings.of(@config),
                                                 directory: @directory || @terminal.cwd, tmux: attached_session,
                                                 **contents.to_h))
      rescue StandardError => e
        warn "obentou: cannot save what the window shows: #{e.message}"
      end

      # A shell that has ended cannot be asked any more, so this happens while it
      # runs: some time after output, when it has done what it was told.
      def expect_directory
        return if @saved_state.nil? || @directory_time

        @directory_time = [now + DIRECTORY_DELAY, @next_question || 0].max
      end

      def update_directory
        return unless @directory_time && now >= @directory_time

        @directory_time = nil
        @next_question = now + DIRECTORY_INTERVAL
        ask_for_directory
      end

      def ask_for_directory
        @directory = @session.directory || @directory
      end
    end
  end
end
