# frozen_string_literal: true

module Obentou
  class Terminal
    # How much programs want to know about keys: the flags of the kitty keyboard
    # protocol, of which each screen has a stack, and modifyOtherKeys of xterm.
    module Keyboard
      KNOWN_FLAGS = 0b11111
      STACK_LIMIT = 8 # As in kitty.
      # What sequences about modified keys call the keys that are not special ones.
      OTHER_KEYS = 4
      MODIFY_LEVELS = (0..2)

      # 0, 1 or 2, on both screens.
      attr_reader :modify_other_keys

      def keyboard_flags = keyboard_stack.last || 0

      private

      def reset_keyboard
        @keyboard_stacks = { false => [], true => [] }
        reset_modified_keys
      end

      # As in xterm, a soft reset also does this.
      def reset_modified_keys = @modify_other_keys = 0

      # XTMODKEYS. The levels of other kinds of keys mean nothing here.
      def change_modified_keys(params)
        keys, level = params
        level = level.to_i
        return reset_modified_keys if keys.nil?

        @modify_other_keys = level if keys == OTHER_KEYS && MODIFY_LEVELS.cover?(level)
      end

      def disable_modified_keys(params) = params[0] == OTHER_KEYS && reset_modified_keys
      def report_modified_keys(params) = params[0] == OTHER_KEYS && reply("\e[>4;#{@modify_other_keys}m")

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
