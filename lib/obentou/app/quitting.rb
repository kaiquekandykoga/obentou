# frozen_string_literal: true

module Obentou
  class App
    # Ends the terminal when the user wants it, but not a program that still runs.
    module Quitting
      # What the menu that SDL makes on macOS has for Quit and Close.
      MENU_KEYS = %w[cmd+q cmd+w].map { |chord| Input::KeyPress.parse(chord) }.freeze

      def quit = @done = true

      private

      def quits?((name, press, action)) = name == :key && action != :release && binding_for(press) == :quit

      def in_menu?((name, press, action))
        Platform.macos? && name == :key && action != :release && MENU_KEYS.include?(press)
      end

      # The user wants to quit. Asking twice is an answer.
      def request_quit
        return quit if !@config.confirms_quit || @quits || @input.asks?(:quit) || !@session&.busy?
        return ask_to_quit unless @terminal.alternate?

        # Closing only detaches a tmux, and loses nothing.
        @quits = ask_tmux(->(client) { client }) do |client|
          @quits = false
          client ? quit : ask_to_quit
        end
        ask_to_quit unless @quits
      end

      def ask_to_quit = ask(:quit, "A program is still running.  return: quit   escape: cancel") { quit }
    end
  end
end
