# frozen_string_literal: true

module Obentou
  class Terminal
    # The switches that programs set with CSI h and clear with CSI l.
    module Modes
      ANSI = { 4 => :insert, 20 => :newline }.freeze

      PRIVATE = {
        1 => :app_cursor, 5 => :reverse_video, 6 => :origin, 7 => :autowrap, 9 => :mouse_press,
        12 => :cursor_blink, 25 => :cursor_visible, 47 => :alternate, 66 => :app_keypad, 69 => :side_margins,
        1000 => :mouse_click,
        1002 => :mouse_drag, 1003 => :mouse_motion, 1004 => :focus_events, 1006 => :mouse_sgr,
        1007 => :alternate_scroll, 1016 => :mouse_pixels, 1047 => :alternate_clear, 1048 => :saved_cursor,
        1049 => :alternate_saved, 2004 => :bracketed_paste, 2026 => :synchronized, 2031 => :theme_updates,
        2048 => :resize_reports
      }.freeze

      # Clusters of codepoints always share a cell: programs cannot change that.
      ALWAYS_SET = [2027].freeze

      # One setting with several values: at most one of them is active.
      MOUSE_TRACKING = %i[mouse_motion mouse_drag mouse_click mouse_press].freeze

      # The same is true for the way in which positions of the mouse are sent.
      MOUSE_ENCODING = %i[mouse_sgr mouse_pixels].freeze

      # Three ways to show one screen: as in xterm, each tells whether it is shown.
      ALTERNATE_SCREEN = %i[alternate alternate_clear alternate_saved].freeze

      # What a soft reset leaves alone, as in xterm.
      KEPT_BY_SOFT_RESET = [
        *MOUSE_TRACKING, *MOUSE_ENCODING, *ALTERNATE_SCREEN, :focus_events, :alternate_scroll, :bracketed_paste,
        :newline, :reverse_video
      ].freeze

      def self.defaults = Set[:autowrap, :cursor_visible, :alternate_scroll]
    end
  end
end
