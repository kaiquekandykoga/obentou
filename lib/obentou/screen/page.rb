# frozen_string_literal: true

module Obentou
  class Screen
    # Extends a screen that only lays out text from an earlier terminal.
    module Page
      # A line that scrolls in takes the background of the text that wraps. Whether it
      # did so in the earlier terminal is in the text, as blanks.
      def linefeed(_style = nil) = super(Style::DEFAULT)

      # Moves all rows above the cursor into the history. If the text goes on in a new
      # row, that is the first one: also when the next character is +wide+ and does
      # not fit.
      def turn(wide:)
        if pending_wrap then complete_wrap
        elsif wide && @x == @cols - 1 then wrap(Style::DEFAULT, gap: true)
        end
        x = @x
        scroll_up(@y, Style::DEFAULT)
        move_to(x, 0)
      end
    end
  end
end
