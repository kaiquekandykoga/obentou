# frozen_string_literal: true

module Obentou
  module Input
    # Encodes keys as https://sw.kovidgoyal.net/kitty/keyboard-protocol/ says.
    # Programs choose the details with +flags+.
    class KittyKeys
      DISAMBIGUATE = 1
      EVENTS = 2
      ALTERNATES = 4
      ALL_KEYS = 8
      TEXT = 16

      REPEAT_AND_RELEASE = { repeat: 2, release: 3 }.freeze
      # A shell still understands these after a program forgot to clean up.
      SHELL_KEYS = { return: 13, tab: 9, backspace: 127 }.freeze
      LETTERS = { up: "A", down: "B", right: "C", left: "D", home: "H", end: "F", begin: "E",
                  f1: "P", f2: "Q", f4: "S" }.freeze
      NUMBERS = { insert: 2, delete: 3, page_up: 5, page_down: 6, f3: 13, f5: 15, f6: 17, f7: 18, f8: 19, f9: 20,
                  f10: 21, f11: 23, f12: 24 }.freeze
      CODES = {
        escape: 27, caps_lock: 57_358, scroll_lock: 57_359, num_lock: 57_360, print_screen: 57_361, pause: 57_362,
        menu: 57_363, media_play: 57_428, media_stop: 57_432, media_next: 57_435, media_previous: 57_436,
        lower_volume: 57_438, raise_volume: 57_439, mute_volume: 57_440, left_shift: 57_441, left_control: 57_442,
        left_alt: 57_443, left_super: 57_444, right_shift: 57_447, right_control: 57_448, right_alt: 57_449,
        right_super: 57_450, alt_gr: 57_453
      }.merge(SHELL_KEYS, (13..24).to_h { |number| [:"f#{number}", 57_363 + number] }).freeze
      KEYPAD_CODES = {
        return: 57_414, left: 57_417, right: 57_418, up: 57_419, down: 57_420, page_up: 57_421, page_down: 57_422,
        home: 57_423, end: 57_424, insert: 57_425, delete: 57_426, "." => 57_409, "/" => 57_410, "*" => 57_411,
        "-" => 57_412, "+" => 57_413, "=" => 57_415
      }.merge((0..9).to_h { |digit| [digit.to_s, 57_399 + digit] }).freeze

      def initialize(flags)
        @flags = flags
      end

      def all_keys? = flag?(ALL_KEYS)
      def events? = flag?(EVENTS)

      # Whether a key that types has to wait for its text. Only the text tells
      # that no input method has taken the key.
      def needs_text? = all_keys?

      # Whether nothing but the text of a key that types is reported. While Alt is
      # held, nobody but the system knows which key and modifiers gave it.
      def only_text?(press) = !all_keys? || (press.alt? && flag?(TEXT))

      # Whether the key has another sequence than without this protocol.
      def encodes?(press, action)
        return true if all_keys?
        return false if press.modifier? || (action == :release && !flag?(EVENTS))
        return flag?(DISAMBIGUATE) && press.modifiers.positive? && action != :release if shell_key?(press)

        flag?(DISAMBIGUATE) || (flag?(EVENTS) && (action != :press || press.super?))
      end

      # +typed+ says that the key gives text, and not only a sequence. +text+ is
      # that text, or the sign of the key while Alt is held.
      def encode(press, action, text: nil, typed: false)
        return if action == :release && !flag?(EVENTS)
        return (encode_text(text) if text && action != :release) if typed && only_text?(press)

        code, final = code_of(press)
        return unless code

        text = nil if action == :release
        code = with_alternates(code, press, text) if flag?(ALTERNATES) && final == "u"
        sequence(code, final, modifiers(press, action), (codepoints(text) if text && typed && flag?(TEXT)))
      end

      # Text without a key, for example from an input method.
      def encode_text(text)
        return text unless all_keys? && flag?(TEXT)

        codepoints(text)&.then { |codes| "\e[0;;#{codes}u" }
      end

      private

      def flag?(flag) = @flags.anybits?(flag)

      # The keypad has keys of its own only in the unambiguous modes.
      def keypad?(press) = press.keypad && flag?(DISAMBIGUATE | ALL_KEYS)

      def shell_key?(press) = SHELL_KEYS.key?(press.key) && !keypad?(press)

      def code_of(press)
        key = press.key
        code = (KEYPAD_CODES[key] if keypad?(press)) || (press.layout_key.ord if key.is_a?(String))
        if code then [code, "u"]
        elsif (letter = LETTERS[key]) then [1, letter]
        elsif (number = NUMBERS[key]) then [number, "~"]
        else CODES[key]&.then { |known| [known, "u"] }
        end
      end

      def with_alternates(code, press, text)
        return code if keypad?(press) || press.key.is_a?(Symbol)

        key = press.layout_key
        shifted = shifted_key(press, text) if press.shift?
        shifted = nil if shifted == key
        us_key = press.us_key unless press.us_key == key
        return code unless shifted || us_key

        "#{code}:#{shifted&.ord}#{":#{us_key.ord}" if us_key}"
      end

      # Only the text tells which sign Shift gives on this keyboard. Ctrl hides it.
      def shifted_key(press, text)
        known = text&.length == 1 && codepoints(text) && !press.ctrl? && !press.super?
        known ? text : KeyPress.shifted(press.layout_key)
      end

      # Returns nil when there is nothing to say.
      def modifiers(press, action)
        parameter = 1 + press.modifiers + locks(press)
        event = REPEAT_AND_RELEASE[action] if flag?(EVENTS)
        return "#{parameter}:#{event}" if event

        parameter if parameter > 1
      end

      # Programs that do not expect the locks still understand shortcuts.
      def locks(press)
        all_keys? || !(press.key.is_a?(String) || shell_key?(press)) ? press.locks : 0
      end

      # Control characters are no text.
      def codepoints(text)
        codes = text.scrub("").gsub(/[[:cntrl:]]/, "").codepoints
        codes.join(":") unless codes.empty?
      end

      def sequence(code, final, modifiers, text)
        return "\e[#{final}" if code == 1 && modifiers.nil?
        return "\e[#{code};#{modifiers};#{text}#{final}" if text

        "\e[#{code}#{";#{modifiers}" if modifiers}#{final}"
      end
    end
  end
end
