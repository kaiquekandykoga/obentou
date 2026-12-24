# frozen_string_literal: true

module Obentou
  module Input
    # A key with its modifiers. +key+ is a symbol for named keys and a string
    # with the unshifted character for the others. +right_alt+ says that the Alt
    # among the modifiers can be AltGr, which chooses another character.
    #
    # The other members are only for programs that ask for every detail: whether
    # the key is on the keypad, the +locks+ that are on, the character of the
    # same place on a US keyboard, or nil, and the character of the layout, which
    # +key+ is not when a shortcut takes the US one. +place+ is a number for the
    # key itself, whatever it does now, or nil.
    KeyPress = Data.define(:key, :modifiers, :right_alt, :keypad, :locks, :us_key, :layout_key, :place)

    class KeyPress
      # The values are the ones that escape sequences use.
      SHIFT = 1
      ALT = 2
      CTRL = 4
      SUPER = 8
      CAPS_LOCK = 64
      NUM_LOCK = 128

      MODIFIERS = {
        "shift" => SHIFT, "alt" => ALT, "option" => ALT, "opt" => ALT, "ctrl" => CTRL, "control" => CTRL,
        "cmd" => SUPER, "command" => SUPER, "super" => SUPER
      }.freeze
      NAMES = {
        "enter" => :return, "return" => :return, "esc" => :escape, "escape" => :escape, "tab" => :tab,
        "backspace" => :backspace, "delete" => :delete, "insert" => :insert, "home" => :home, "end" => :end,
        "pageup" => :page_up, "pagedown" => :page_down, "up" => :up, "down" => :down, "left" => :left,
        "right" => :right, "begin" => :begin, "space" => " ", "plus" => "+", "minus" => "-",
        **(1..24).to_h { |n| ["f#{n}", :"f#{n}"] }
      }.freeze

      # The names that a chord is written with.
      MODIFIER_NAMES = {
        (Platform.macos? ? "cmd" : "super") => SUPER, "ctrl" => CTRL, "alt" => ALT, "shift" => SHIFT
      }.freeze
      KEY_NAMES = NAMES.invert.freeze

      # Keys that change what other keys do.
      MODIFIER_KEYS = %i[
        left_shift left_control left_alt left_super right_shift right_control right_alt right_super alt_gr
        caps_lock num_lock scroll_lock
      ].freeze
      # Keys that only programs with a use for every key want to know about.
      SILENT_KEYS = [
        *MODIFIER_KEYS, :print_screen, :pause, :menu, :media_play, :media_stop, :media_next, :media_previous,
        :lower_volume, :raise_volume, :mute_volume
      ].freeze

      SDL_SCANCODE = 1 << 30
      SDL_CHARACTERS = { 8 => :backspace, 9 => :tab, 13 => :return, 27 => :escape, 127 => :delete }.freeze
      SDL_SCANCODES = {
        73 => :insert, 74 => :home, 75 => :page_up, 77 => :end, 78 => :page_down, 79 => :right, 80 => :left,
        81 => :down, 82 => :up, 88 => :return, **(1..12).to_h { |n| [57 + n, :"f#{n}"] },
        **(13..24).to_h { |n| [91 + n, :"f#{n}"] },
        # The keypad.
        84 => "/", 85 => "*", 86 => "-", 87 => "+", **(1..9).to_h { |n| [88 + n, n.to_s] }, 98 => "0", 99 => ".",
        103 => "=",
        # The silent ones.
        57 => :caps_lock, 70 => :print_screen, 71 => :scroll_lock, 72 => :pause, 83 => :num_lock, 101 => :menu,
        118 => :menu, 127 => :mute_volume, 128 => :raise_volume, 129 => :lower_volume, 224 => :left_control,
        225 => :left_shift, 226 => :left_alt, 227 => :left_super, 228 => :right_control, 229 => :right_shift,
        230 => :right_alt, 231 => :right_super, 257 => :alt_gr, 258 => :media_next, 259 => :media_previous,
        260 => :media_stop, 261 => :media_play
      }.freeze
      SDL_KEYPAD = [*84..99, 103].freeze
      SDL_NUM_LOCK = 0x1000
      SDL_CAPS_LOCK = 0x2000
      # What the keypad does without Num Lock. A Mac has no such key.
      SDL_KEYPAD_MOVES = {
        89 => :end, 90 => :down, 91 => :page_down, 92 => :left, 93 => :begin, 94 => :right, 95 => :home, 96 => :up,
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
        # Reads a chord such as "ctrl+shift+c". The last "+" of "ctrl++" is the
        # key, but "ctrl+" is a mistake.
        def parse(chord)
          *modifiers, name = chord.to_s.downcase.sub(/(\A|\+)\+\z/, '\1plus').split("+", -1)
          key = NAMES[name] || (name if name&.length == 1)
          raise ArgumentError, "unknown key: #{chord.inspect}" unless key

          bits = modifiers.reduce(0) do |known, modifier|
            known | MODIFIERS.fetch(modifier) { raise ArgumentError, "unknown modifier: #{modifier.inspect}" }
          end
          new(key:, modifiers: bits)
        end

        # Returns nil for unknown keys. +scancode+ is the place of the key:
        # shortcuts need it on keyboards without Latin letters.
        def from_sdl(symbol, state, scancode = nil, platform: Platform.current)
          modifiers = modifiers_from_sdl(state)
          num_lock = platform != :macos && state.anybits?(SDL_NUM_LOCK) # A Mac has none, whatever SDL says.
          named = symbol.anybits?(SDL_SCANCODE)
          # Shift turns Num Lock around.
          digits = platform == :macos || (num_lock ^ modifiers.anybits?(SHIFT))
          key = named ? named_key(symbol ^ SDL_SCANCODE, num_lock: digits) : character_key(symbol)
          return unless key

          us_key = US_CHARACTERS[scancode]
          shortcut = us_key && modifiers.anybits?(CTRL | SUPER) && key.to_s.match?(OTHER_SCRIPT)
          new(key: shortcut ? us_key : key, modifiers:, right_alt: platform != :macos && state.anybits?(SDL_RIGHT_ALT),
              keypad: named && SDL_KEYPAD.include?(symbol ^ SDL_SCANCODE), us_key:, layout_key: key,
              place: scancode&.nonzero? || (symbol ^ SDL_SCANCODE if named),
              locks: (state.anybits?(SDL_CAPS_LOCK) ? CAPS_LOCK : 0) | (num_lock ? NUM_LOCK : 0))
        end

        # The sign or the capital of a character.
        def shifted(character)
          SHIFTED[character] || character.upcase.then { |capital| capital.length == 1 ? capital : character }
        end

        def modifiers_from_sdl(state)
          SDL_MODIFIERS.sum { |mask, modifier| state.anybits?(mask) ? modifier : 0 }
        end

        private

        def character_key(symbol)
          SDL_CHARACTERS[symbol] || (symbol.chr(Encoding::UTF_8) if symbol.between?(32, 0x10FFFF))
        end

        def named_key(scancode, num_lock:)
          keys = !num_lock && SDL_KEYPAD_MOVES.key?(scancode) ? SDL_KEYPAD_MOVES : SDL_SCANCODES
          keys[scancode]
        end
      end

      def initialize(key:, modifiers:, right_alt: false, keypad: false, locks: 0, us_key: nil, layout_key: key,
                     place: nil)
        super
      end

      # Bindings are looked up with a press: only the chord counts.
      def ==(other)
        other.is_a?(KeyPress) && key == other.key && modifiers == other.modifiers && right_alt == other.right_alt
      end
      alias eql? ==

      def hash = [key, modifiers, right_alt].hash

      # The chord, as parse reads it.
      def to_s
        [*MODIFIER_NAMES.filter_map { |name, bit| name if modifiers.anybits?(bit) }, KEY_NAMES[key] || key].join("+")
      end

      def modifier? = MODIFIER_KEYS.include?(key)
      def silent? = SILENT_KEYS.include?(key)

      # What the key types on a US keyboard, if it is no named key. The capital
      # of "ß" would be two letters, and the keypad has no other signs.
      def character = shift? && !keypad && key.is_a?(String) ? self.class.shifted(key) : key

      def shift? = modifiers.anybits?(SHIFT)
      def alt? = modifiers.anybits?(ALT)
      def ctrl? = modifiers.anybits?(CTRL)
      def super? = modifiers.anybits?(SUPER)
    end
  end
end
