# frozen_string_literal: true

module Obentou
  module Input
    # A key with its modifiers. +key+ is a symbol for named keys and a string
    # with the unshifted character for the others.
    KeyPress = Data.define(:key, :modifiers)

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
      SDL_MODIFIERS = { 0x003 => SHIFT, 0x0C0 => CTRL, 0x300 => ALT, 0xC00 => SUPER }.freeze

      class << self
        # Reads a chord such as "ctrl+shift+c".
        def parse(chord)
          *modifiers, name = chord.downcase.split("+")
          key = NAMES[name] || (name if name&.length == 1)
          raise ArgumentError, "unknown key: #{chord.inspect}" unless key

          bits = modifiers.reduce(0) do |known, modifier|
            known | MODIFIERS.fetch(modifier) { raise ArgumentError, "unknown modifier: #{modifier.inspect}" }
          end
          new(key:, modifiers: bits)
        end

        # Returns nil for keys that do nothing on their own.
        def from_sdl(symbol, state)
          key = if symbol.anybits?(SDL_SCANCODE) then SDL_SCANCODES[symbol ^ SDL_SCANCODE]
                else SDL_CHARACTERS[symbol] || (symbol.chr(Encoding::UTF_8) if symbol.between?(32, 0x10FFFF))
                end
          new(key:, modifiers: modifiers_from_sdl(state)) if key
        end

        def modifiers_from_sdl(state)
          SDL_MODIFIERS.sum { |mask, modifier| state.anybits?(mask) ? modifier : 0 }
        end
      end

      def shift? = modifiers.anybits?(SHIFT)
      def alt? = modifiers.anybits?(ALT)
      def ctrl? = modifiers.anybits?(CTRL)
      def super? = modifiers.anybits?(SUPER)
    end
  end
end
