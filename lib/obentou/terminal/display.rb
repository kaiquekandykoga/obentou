# frozen_string_literal: true

module Obentou
  class Terminal
    # Text and images that scripts show between the output of the program.
    module Display
      # Shows text that does not come from the program, whose output can have
      # ended inside a sequence, a character or a cluster. Callbacks can use it.
      # The program does not know about it, so its style and charsets come back, and
      # its modes do not garble the text. The same is true for the cursor and the
      # modes that it has saved, and for an image that it has only sent in part.
      # A program that uses the alternate screen would never draw it again, so the
      # text goes to the primary one.
      def display(text)
        interrupted = @active_parser
        resets = @full_resets
        state = [@style, @charsets, @charset, @single_shift, @last_char, @kitty_command, @iterm_file]
        insert = @modes.delete?(:insert)
        cut = !mode?(:autowrap)
        toggle_mode(:autowrap, true) if cut
        @active_parser = Parser.new(self)
        @tail = @kitty_command = @iterm_file = nil
        reset_text_state
        behind_program { keep_saved_state { @active_parser.feed(to_utf8(text)) } }
      ensure
        @active_parser = interrupted
        @tail = @kitty_command = @iterm_file = nil
        if @full_resets == resets # Otherwise the text has also reset the program.
          @style, @charsets, @charset, @single_shift, @last_char, @kitty_command, @iterm_file = state
          @modes.add(:insert) if insert
          toggle_mode(:autowrap, false) if cut
        end
      end

      # Runs the block with the primary screen in the place of the alternate one, and
      # returns its value. The program on the alternate screen notices nothing, and
      # what the block shows is there when the program ends. The cursor that was saved
      # when it started follows, so that the next text comes after that of the block.
      def behind_program
        return yield unless alternate?

        resets = @full_resets
        follows = @primary.at_saved_position?
        @screen = @primary
        @screen.restore_position if follows # A wrap can be pending there.
        begin
          yield
        ensure
          @primary.save_position if follows && @full_resets == resets
          @screen = mode?(:alternate) ? @alternate : @primary # The block can have changed the mode.
        end
      end

      private

      # What the program has saved comes back after the block, unless that has also
      # reset the program.
      def keep_saved_state
        resets = @full_resets
        saved = [@saved_modes.dup, @saved_cursors.dup, @primary.saved_position, @alternate.saved_position]
        yield
      ensure
        @saved_modes, @saved_cursors, @primary.saved_position, @alternate.saved_position = saved if
          @full_resets == resets
      end

      # Bytes, like those of a program, are taken for UTF-8.
      def to_utf8(text)
        return text if text.encoding == Encoding::BINARY

        text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "\uFFFD")
      end
    end
  end
end
