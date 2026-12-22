# frozen_string_literal: true

module Obentou
  module Input
    # Encodes keys the way xterm does.
    class KeyEncoder
      CURSOR_KEYS = { up: "A", down: "B", right: "C", left: "D", home: "H", end: "F" }.freeze
      FUNCTION_KEYS = { f1: "P", f2: "Q", f3: "R", f4: "S" }.freeze
      NUMBERED_KEYS = {
        insert: 2, delete: 3, page_up: 5, page_down: 6, f5: 15, f6: 17, f7: 18, f8: 19, f9: 20, f10: 21, f11: 23,
        f12: 24, f13: 25, f14: 26, f15: 28, f16: 29, f17: 31, f18: 32, f19: 33, f20: 34,
        f21: 42, f22: 43, f23: 44, f24: 45
      }.freeze
      # What Ctrl does to keys other than letters.
      CONTROLS = {
        " " => "\0", "2" => "\0", "@" => "\0", "`" => "\0", "3" => "\e", "[" => "\e", "4" => "\x1C",
        "\\" => "\x1C", "5" => "\x1D", "]" => "\x1D", "6" => "\x1E", "^" => "\x1E", "7" => "\x1F", "/" => "\x1F",
        "-" => "\x1F", "_" => "\x1F", "8" => "\x7F", "?" => "\x7F"
      }.freeze
      # The other half of the keys on a US keyboard, for Shift with Alt or Ctrl.
      SHIFTED = "`1234567890-=[]\\;',./".chars.zip("~!@\#$%^&*()_+{}|:\"<>?".chars).to_h.freeze

      # Without +alt_sends_escape+, Alt only composes characters.
      def initialize(alt_sends_escape: true)
        @alt_sends_escape = alt_sends_escape
      end

      # Returns nil when the key should produce text, or nothing.
      def encode(press, modes)
        return if press.super?

        press.key.is_a?(Symbol) ? encode_named(press, modes) : encode_character(press)
      end

      private

      def encode_named(press, modes)
        key = press.key
        parameter = press.modifiers + 1
        if (final = CURSOR_KEYS[key])
          return "\e[1;#{parameter}#{final}" if parameter > 1

          modes.include?(:app_cursor) ? "\eO#{final}" : "\e[#{final}"
        elsif (final = FUNCTION_KEYS[key]) then parameter > 1 ? "\e[1;#{parameter}#{final}" : "\eO#{final}"
        elsif (number = NUMBERED_KEYS[key]) then parameter > 1 ? "\e[#{number};#{parameter}~" : "\e[#{number}~"
        else encode_editing(press, modes)
        end
      end

      def encode_editing(press, modes)
        code = case press.key
               when :return then modes.include?(:newline) ? "\r\n" : "\r"
               when :escape then "\e"
               when :tab then press.shift? ? "\e[Z" : "\t"
               when :backspace then press.ctrl? ? "\b" : "\x7F"
               else return
               end
        press.alt? ? "\e#{code}" : code
      end

      def encode_character(press)
        alt = press.alt? && @alt_sends_escape
        if press.ctrl?
          code = control_code(press) or return
          return alt ? "\e#{code}" : code
        end
        return unless alt

        "\e#{press.shift? ? SHIFTED.fetch(press.key) { press.key.upcase } : press.key}"
      end

      def control_code(press)
        key = press.key
        return (key.ord & 0x1F).chr if key.match?(/\A[a-z]\z/)

        (CONTROLS[SHIFTED[key]] if press.shift?) || CONTROLS[key]
      end
    end
  end
end
