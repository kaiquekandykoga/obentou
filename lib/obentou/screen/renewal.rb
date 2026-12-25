# frozen_string_literal: true

module Obentou
  class Screen
    # A program can ask for a full reset thousands of times at once, so a screen
    # that is still like a new one stays.
    module Renewal
      # Returns a screen like a new one of the same size.
      def renew = untouched? ? self : Screen.new(cols: @cols, rows: @rows, history_limit: @history_limit)

      private

      # The lines come last, since only looking at them takes time.
      def untouched?
        @x.zero? && @y.zero? && @base.zero? && !@at_end && @autowrap && @saved_position == [0, 0] &&
          @top.zero? && @bottom == @rows - 1 && @history.empty? && @placements.empty? && @commands.empty? &&
          !@last_command && !@follower && @lines.none?(&:changed)
      end
    end
  end
end
