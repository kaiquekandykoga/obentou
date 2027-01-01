# frozen_string_literal: true

module Obentou
  module Input
    # The shortcuts that macOS uses itself to switch the keyboard (the input
    # source). It reports them to the window all the same, but they are not for
    # the program.
    class SystemShortcuts
      # The flags of Cocoa. It sets others too, such as one for the function keys.
      MODIFIERS = {
        0x20000 => KeyPress::SHIFT, 0x40000 => KeyPress::CTRL, 0x80000 => KeyPress::ALT, 0x100000 => KeyPress::SUPER
      }.freeze
      NO_CHARACTER = 65_535
      # By the number that a Mac gives to the key.
      FUNCTION_KEYS = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90
      ].each.with_index(1).to_h { |code, number| [code, :"f#{number}"] }.freeze

      def self.system_source
        Platform.macos? ? -> { Native::CoreFoundation.load.input_source_shortcuts } : -> { [] }
      end

      # +source+ returns the character, the number of the key and the flags of
      # each shortcut that is turned on.
      def initialize(source = self.class.system_source)
        @source = source
        @keys = {}
      end

      # Reads the setting, which the user can change at any time.
      def look
        @keys = @source.call.each_with_object({}) do |(character, code, flags), keys|
          modifiers = MODIFIERS.sum { |flag, modifier| flags.anybits?(flag) ? modifier : 0 }
          key = key_of(character, code, modifiers)
          (keys[modifiers] ||= []) << key if key
        end
      rescue StandardError, LoadError
        @keys = {}
      end

      # This runs for every key, and so only looks at what is known.
      def include?(press)
        keys = @keys[press.modifiers] or return false

        keys.include?(press.key) || keys.include?(press.layout_key)
      end

      private

      # Returns nil for what cannot be a shortcut, such as a key that types.
      def key_of(character, code, modifiers)
        return FUNCTION_KEYS[code] if character == NO_CHARACTER

        character.chr(Encoding::UTF_8).downcase if modifiers.anybits?(~KeyPress::SHIFT)
      end
    end
  end
end
