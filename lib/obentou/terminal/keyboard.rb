# frozen_string_literal: true

module Obentou
  class Terminal
    # The flags of the kitty keyboard protocol: how much programs want to know
    # about keys. Each screen has a stack of them.
    module Keyboard
      KNOWN_FLAGS = 0b11111
      STACK_LIMIT = 8 # As in kitty.

      def keyboard_flags = keyboard_stack.last || 0

      private

      def reset_keyboard = @keyboard_stacks = { false => [], true => [] }
      def keyboard_stack = @keyboard_stacks[alternate?]

      def report_keyboard_flags(_params) = reply("\e[?#{keyboard_flags}u")

      def push_keyboard_flags(params)
        keyboard_stack << (params[0].to_i & KNOWN_FLAGS)
        keyboard_stack.shift if keyboard_stack.size > STACK_LIMIT
      end

      def pop_keyboard_flags(params) = keyboard_stack.pop(count(params))

      def change_keyboard_flags(params)
        flags = params[0].to_i & KNOWN_FLAGS
        flags = case params[1] || 1
                when 1 then flags
                when 2 then keyboard_flags | flags
                when 3 then keyboard_flags & ~flags
                else return
                end
        keyboard_stack.pop
        keyboard_stack << flags
      end
    end
  end
end
