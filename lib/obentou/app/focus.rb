# frozen_string_literal: true

module Obentou
  class App
    # What changes when the window gets or loses the focus. The user can have
    # changed the settings of the system meanwhile.
    module Focus
      def focused? = @focused

      # Whether the system uses this key itself, to switch the keyboard.
      def system_shortcut?(press) = @system_shortcuts.include?(press)

      private

      def change_focus(focused)
        @focused = focused
        @blinking = false
        if focused
          @themes.refresh
          @system_shortcuts.look
          @text_area = nil # SDL has forgotten it.
        else
          @input.lose_focus
        end
        send_bytes(focused ? "\e[I" : "\e[O") if @terminal.mode?(:focus_events)
        run_hooks(focused ? :focus : :blur)
        @status_bar.change
        redraw
      end
    end
  end
end
