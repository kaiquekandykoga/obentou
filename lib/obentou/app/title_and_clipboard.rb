# frozen_string_literal: true

module Obentou
  class App
    # Passes on the title and the text that a program has copied. The system takes
    # long for both, and a program can set them with every line that it writes: so
    # the system gets only the last ones, once in a round of the main loop.
    module TitleAndClipboard
      # What the program has copied has to be there before anything else uses the clipboard.
      def clipboard
        write_clipboard
        @window.clipboard
      end

      def clipboard=(text)
        @copied = nil # It would be replaced at once.
        @window.clipboard = text
      end

      private

      def show_title
        # Programs like vim put the empty title back that was there before them.
        title = @terminal.title.empty? ? TITLE : @terminal.title
        @window.title = @shown_title = title unless title == @shown_title
      end

      def write_clipboard
        self.clipboard = @copied if @copied
      end
    end
  end
end
