# frozen_string_literal: true

module Obentou
  module Input
    # Encodes keys the way xterm does, or the one of kitty when a program asked
    # for it with +flags+. With +modify_other_keys+, those that have no sequence of
    # their own tell their modifiers too, see ModifiedKeys.
    class KeyEncoder
      CURSOR_KEYS = { up: "A", down: "B", right: "C", left: "D", home: "H", end: "F", begin: "E" }.freeze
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

      # The modes of a terminal that change what a key sends.
      MODES = %i[app_cursor newline].freeze

      # What a key sends to the program of +terminal+ now.
      def self.for(terminal, config)
        new(alt_sends_escape: config.alt_sends_escape, flags: terminal.keyboard_flags,
            modify_other_keys: terminal.modify_other_keys, modes: MODES.select { |name| terminal.mode?(name) })
      end

      # Without +alt_sends_escape+, Alt only composes characters.
      def initialize(alt_sends_escape: true, flags: 0, modify_other_keys: 0, modes: [])
        @modes = modes
        @alt_sends_escape = alt_sends_escape
        @kitty = KittyKeys.new(flags)
        @modified = ModifiedKeys.new(flags.zero? ? modify_other_keys : 0, alt_sends_escape:)
      end

      # +action+ is :press, :repeat or :release, and +text+ what the key typed,
      # if that is known. Returns nil when the key should produce text, or nothing.
      # +typed+ is whether it types, which the modifiers of a release do not tell.
      def encode(press, modes = @modes, action: :press, text: nil, typed: types_text?(press, text))
        return (text unless action == :release) if typed && !@kitty.all_keys?
        return @kitty.encode(press, action, text:, typed:) if @kitty.encodes?(press, action)

        encode_like_xterm(press, modes, text) unless action == :release
      end

      # Text that arrived without a key.
      def encode_text(text) = @kitty.encode_text(text)

      # Whether the program gets nothing but the text of the key, and so cannot know
      # which one is released.
      def only_text?(press, text) = types_text?(press, text) && @kitty.only_text?(press)

      # Whether the program wants to know when a key is up again.
      def releases? = @kitty.events?

      # Whether +encode+ should wait for the text of the key. The right Alt can
      # be AltGr, and which sign Shift gives depends on the keyboard. On a Mac,
      # Option chooses another character in any case, and so does Ctrl a control
      # character.
      def needs_text?(press, action: :press)
        return false if action == :release || !press.key.is_a?(String) || press.ctrl? || press.super?
        return press.right_alt || (press.shift? && !Platform.macos?) if press.alt? && @alt_sends_escape

        @kitty.needs_text?
      end

      private

      def types_text?(press, text)
        return false if !press.key.is_a?(String) || press.ctrl? || press.super?

        !press.alt? || !@alt_sends_escape || alt_gr?(press, text)
      end

      # Another text than the one of the key: this was AltGr and not Alt.
      def alt_gr?(press, text) = press.right_alt && !text.nil? && !press.character.casecmp?(text)

      def encode_like_xterm(press, modes, text)
        return if press.super?

        sign = sign(press, text) if press.key.is_a?(String)
        modified = @modified.encode(press, sign)
        return modified if modified
        return encode_named(press, modes) if press.key.is_a?(Symbol)

        text && press.alt? && !press.ctrl? && !press.right_alt ? "\e#{text}" : encode_character(press)
      end

      # What the key would type without Ctrl and Alt.
      def sign(press, text)
        return press.character if press.ctrl?

        text && !press.right_alt ? text : character_with_locks(press)
      end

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
        return unless alt || press.ctrl?

        code = press.ctrl? ? control_code(press) || press.character : character_with_locks(press)
        alt ? "\e#{code}" : code
      end

      # Caps Lock turns Shift around, but only for letters.
      def character_with_locks(press)
        letter = press.locks.anybits?(KeyPress::CAPS_LOCK) && press.key.match?(/\A\p{L}\z/)
        (letter ? press.with(modifiers: press.modifiers ^ KeyPress::SHIFT) : press).character
      end

      def control_code(press)
        key = press.key
        return (key.ord & 0x1F).chr if key.match?(/\A[a-z]\z/)

        CONTROLS[press.character] || CONTROLS[key]
      end
    end
  end
end
