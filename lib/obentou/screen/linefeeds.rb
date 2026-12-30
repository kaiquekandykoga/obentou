# frozen_string_literal: true

module Obentou
  class Screen
    # A few bytes can place an image that is a thousand rows high.
    module Linefeeds
      # Does the same as #linefeed, +count+ times, but takes much less time.
      def linefeeds(count, style = Style::DEFAULT)
        return unless count.positive?

        @at_end = false
        steps = [count, (@y > @bottom ? @rows - 1 : @bottom) - @y].min
        @y += steps
        scroll_far(count - steps, style) if count > steps && @y == @bottom && between_side_margins?
      end

      private

      # The first scroll leaves only blank lines in the region.
      def scroll_far(count, style)
        scroll_up(count, style)
        rest = count - (@bottom - @top + 1)
        return unless rest.positive?

        # A kitty image can be higher than the region, and then goes on moving.
        scrolls_into_history? ? scroll_blank_lines(rest, style) : move_placements(@top, -rest)
      end

      # They stay the same while as many go to the history. Only those that it can
      # keep have to exist.
      def scroll_blank_lines(count, style)
        scroll_into_history(count)
        push_blank_lines(count, style) if @history_limit.positive?
        drop_lost_marks
      end

      # A line that leaves a full history and was never changed is as good as a new
      # one, and it takes no time to build.
      def push_blank_lines(count, style)
        blank = Line.new(@cols, style)
        [count, @history_limit].min.times do
          oldest = @history.shift if @history.size == @history_limit
          @history << (oldest.nil? || oldest.changed || blank.changed ? blank.dup : oldest)
        end
        @scroll_offset = [@scroll_offset + count, @history.size].min if @scroll_offset.positive?
      end
    end
  end
end
