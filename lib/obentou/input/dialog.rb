# frozen_string_literal: true

module Obentou
  module Input
    # Something that takes the keyboard away from the program for a while. This
    # one does nothing until it is closed.
    class Dialog
      def initialize
        @open = true
      end

      def open? = @open
      def close = @open = false

      # The action that opens it, or nil. When it is chosen again, +again+ is called.
      def action = nil
      def again = nil

      # Returns whether the text of the key, if there is one, has no use any more.
      # A key that is held comes again with +repeated+.
      def key(press, repeated: false)
        close if press.key == :escape && !repeated
        true
      end

      def text(_text) = nil
      def paste(_text) = nil
      # Whether it has a place for text, and so for an input method.
      def text? = false

      # Whether +step+ has something to do at once.
      def waiting? = false
      # Runs once in every round of the main loop. Returns true when it looks
      # different now.
      def step = false

      # As in Gpu::View.
      def bar = nil
      def labels = []
      def list = []
      def highlights(_version) = []
    end
  end
end
