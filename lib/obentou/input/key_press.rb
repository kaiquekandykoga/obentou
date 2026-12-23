# frozen_string_literal: true

module Obentou
  module Input
    # A key with its modifiers. +key+ is a symbol for named keys and a string
    # with the unshifted character for the others. +right_alt+ says that the Alt
    # among the modifiers can be AltGr, which chooses another character.
    KeyPress = Data.define(:key, :modifiers, :right_alt)

    class KeyPress
      # The values are the ones that escape sequences use.
      SHIFT = 1
      ALT = 2
      CTRL = 4
      SUPER = 8

      MODIFIERS = {
        "shift" => SHIFT, "alt" => ALT, "option" => ALT, "opt" => ALT, "ctrl" => CTRL, "control" => CTRL,
        "cmd" => SUPER, "command" => SUPER, "super" => SUPER
      }.freeze
      NAMES = {
        "enter" => :return, "return" => :return, "esc" => :escape, "escape" => :escape, "tab" => :tab,
        "backspace" => :backspace, "delete" => :delete, "insert" => :insert, "home" => :home, "end" => :end,
        "pageup" => :page_up, "pagedown" => :page_down, "up" => :up, "down" => :down, "left" => :left,
        "right" => :right, "space" => " ", "plus" => "+", "minus" => "-", **(1..24).to_h { |n| ["f#{n}", :"f#{n}"] }
      }.freeze

      SDL_SCANCODE = 1 << 30
      SDL_CHARACTERS = { 8 => :backspace, 9 => :tab, 13 => :return, 27 => :escape, 127 => :delete }.freeze
      SDL_SCANCODES = {
        73 => :insert, 74 => :home, 75 => :page_up, 77 => :end, 78 => :page_down, 79 => :right, 80 => :left,
        81 => :down, 82 => :up, 88 => :return, **(1..12).to_h { |n| [57 + n, :"f#{n}"] },
        **(13..24).to_h { |n| [91 + n, :"f#{n}"] },
        # The keypad.
        84 => "/", 85 => "*", 86 => "-", 87 => "+", **(1..9).to_h { |n| [88 + n, n.to_s] }, 98 => "0", 99 => ".",
        103 => "="
      }.freeze
      SDL_NUM_LOCK = 0x1000
      # What the keypad does without Num Lock. A Mac has no such key.
      SDL_KEYPAD_MOVES = {
        89 => :end, 90 => :down, 91 => :page_down, 92 => :left, 93 => nil, 94 => :right, 95 => :home, 96 => :up,
        97 => :page_up, 98 => :insert, 99 => :delete
      }.freeze
      # The characters of a US keyboard by their place.
      US_CHARACTERS = {
        **[*"a".."z", *"1".."9", "0"].each_with_index.to_h { |character, index| [4 + index, character] },
        45 => "-", 46 => "=", 47 => "[", 48 => "]", 49 => "\\", 51 => ";", 52 => "'", 53 => "`", 54 => ",", 55 => ".",
        56 => "/"
      }.freeze
      # Signs such as "´" and "§" are on keyboards with Latin letters too.
      OTHER_SCRIPT = /[^\p{Latin}\p{Common}]/
      # The other half of the keys on a US keyboard.
      SHIFTED = "`1234567890-=[]\\;',./".chars.zip("~!@\#$%^&*()_+{}|:\"<>?".chars).to_h.freeze
      SDL_RIGHT_ALT = 0x200
      SDL_MODIFIERS = { 0x003 => SHIFT, 0x0C0 => CTRL, 0x300 => ALT, 0xC00 => SUPER }.freeze

      class << self
        # Reads a chord such as "ctrl+shift+c".
        def parse(chord)
          *modifiers, name = chord.to_s.downcase.split("+")
          key = NAMES[name] || (name if name&.length == 1)
          raise ArgumentError, "unknown key: #{chord.inspect}" unless key

          bits = modifiers.reduce(0) do |known, modifier|
            known | MODIFIERS.fetch(modifier) { raise ArgumentError, "unknown modifier: #{modifier.inspect}" }
          end
          new(key:, modifiers: bits)
        end

        # Returns nil for keys that do nothing on their own. +scancode+ is the
        # place of the key: shortcuts need it on keyboards without Latin letters.
        def from_sdl(symbol, state, scancode = nil, platform: Platform.current)
          modifiers = modifiers_from_sdl(state)
          key = if symbol.anybits?(SDL_SCANCODE)
                  num_lock = state.anybits?(SDL_NUM_LOCK) ^ modifiers.anybits?(SHIFT) # Shift turns it around.
                  named_key(symbol ^ SDL_SCANCODE, num_lock: platform == :macos || num_lock)
                else
                  SDL_CHARACTERS[symbol] || (symbol.chr(Encoding::UTF_8) if symbol.between?(32, 0x10FFFF))
                end
          key = US_CHARACTERS.fetch(scancode, key) if modifiers.anybits?(CTRL | SUPER) && key.to_s.match?(OTHER_SCRIPT)
          new(key:, modifiers:, right_alt: platform != :macos && state.anybits?(SDL_RIGHT_ALT)) if key
        end

        def modifiers_from_sdl(state)
          SDL_MODIFIERS.sum { |mask, modifier| state.anybits?(mask) ? modifier : 0 }
        end

        private

        def named_key(scancode, num_lock:)
          keys = !num_lock && SDL_KEYPAD_MOVES.key?(scancode) ? SDL_KEYPAD_MOVES : SDL_SCANCODES
          keys[scancode]
        end
      end

      def initialize(key:, modifiers:, right_alt: false) = super

      # What the key types on a US keyboard, if it is no named key. The capital
      # of "ß" would be two letters.
      def character
        return key unless shift? && key.is_a?(String)

        SHIFTED[key] || key.upcase.then { |capital| capital.length == 1 ? capital : key }
      end

      def shift? = modifiers.anybits?(SHIFT)
      def alt? = modifiers.anybits?(ALT)
      def ctrl? = modifiers.anybits?(CTRL)
      def super? = modifiers.anybits?(SUPER)
    end
  end
end
