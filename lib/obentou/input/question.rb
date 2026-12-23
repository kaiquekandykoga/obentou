# frozen_string_literal: true

module Obentou
  module Input
    # Asks before something happens that cannot be taken back.
    class Question < Dialog
      # Says what it is about.
      attr_reader :kind

      def initialize(kind, text, &answer)
        super()
        @kind = kind
        @text = text
        @answer = answer
      end

      def bar = [@text, nil]

      # A key that is still held from before is no answer.
      def key(press, repeated: false)
        super
        return true if press.key != :return || repeated

        close
        @answer.call
        true
      end
    end
  end
end
