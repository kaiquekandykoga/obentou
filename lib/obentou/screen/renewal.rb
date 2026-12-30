# frozen_string_literal: true

module Obentou
  class Screen
    # A program can ask for a full reset thousands of times at once, so a screen
    # that is still like a new one stays.
    module Renewal
      # Returns a screen like a new one of the same size. A command that runs goes
      # on there: programs also reset the terminal only to clear it.
      def renew
        screen = untouched? ? self : Screen.new(cols: @cols, rows: @rows, history_limit: @history_limit)
        screen.continue_command(@last_command)
        screen
      end

      protected

      # Like one whose prompt has left the history, it is not among #commands.
      def continue_command(command)
        @last_command = (command if command&.running?)
        @last_command&.restart
      end

      private

      # The newest command does not count, as #continue_command sets it. The lines
      # come last, since only looking at them takes time.
      def untouched?
        @x.zero? && @y.zero? && @base.zero? && !@at_end && @autowrap && @saved_position == [0, 0] &&
          @top.zero? && @bottom == @rows - 1 && !@margins && @history.empty? && @placements.empty? &&
          @commands.empty? && !@follower && @lines.none?(&:changed)
      end
    end
  end
end
