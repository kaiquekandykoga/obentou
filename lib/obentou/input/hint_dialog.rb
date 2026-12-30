# frozen_string_literal: true

module Obentou
  module Input
    # Shows labels on what is worth opening or copying, until one is typed.
    class HintDialog < Dialog
      LETTER = /\A[a-z]\z/

      # +patterns+ are regular expressions of the user. The block gets the hint
      # that was chosen.
      def initialize(terminal, patterns, &choose)
        super()
        @terminal = terminal
        @choose = choose
        @hints = Hints.new(terminal.screen, patterns:, panes: Panes.of(terminal))
        @view = view
        close if @hints.empty?
      end

      def action = :hints

      # The place of a key tells its letter on a keyboard without Latin ones.
      def key(press, repeated: false)
        super
        return true if repeated || !open?

        @hints.back if press.key == :backspace
        letter = [press.layout_key, press.us_key].find { |key| key.is_a?(String) && key.match?(LETTER) }
        return true if letter.nil? || press.ctrl? || press.alt? || press.super?

        if (hint = @hints.press(letter))
          close
          @choose.call(hint)
        end
        true
      end

      def labels = @hints.labels

      # The labels belong to what was visible when they appeared.
      def step
        return false if @view == view

        close
        true
      end

      private

      def view
        screen = @terminal.screen
        [screen.object_id, screen.viewport_top, screen.cols, screen.rows]
      end
    end
  end
end
