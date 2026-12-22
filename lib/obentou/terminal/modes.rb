# frozen_string_literal: true

module Obentou
  class Terminal
    # The switches that programs set with CSI h and clear with CSI l.
    module Modes
      ANSI = { 4 => :insert, 20 => :newline }.freeze

      PRIVATE = {
        1 => :app_cursor, 6 => :origin, 7 => :autowrap, 9 => :mouse_press, 12 => :cursor_blink,
        25 => :cursor_visible, 47 => :alternate, 66 => :app_keypad, 1000 => :mouse_click, 1002 => :mouse_drag,
        1003 => :mouse_motion, 1004 => :focus_events, 1006 => :mouse_sgr, 1007 => :alternate_scroll,
        1047 => :alternate_clear, 1048 => :saved_cursor, 1049 => :alternate_saved, 2004 => :bracketed_paste,
        2026 => :synchronized
      }.freeze

      # One setting with several values: at most one of them is active.
      MOUSE_TRACKING = %i[mouse_motion mouse_drag mouse_click mouse_press].freeze

      # What a soft reset leaves alone, as in xterm.
      KEPT_BY_SOFT_RESET = [
        *MOUSE_TRACKING, :mouse_sgr, :focus_events, :alternate_scroll, :bracketed_paste,
        :alternate, :alternate_clear, :alternate_saved
      ].freeze

      def self.defaults = Set[:autowrap, :cursor_visible, :alternate_scroll]
    end
  end
end
