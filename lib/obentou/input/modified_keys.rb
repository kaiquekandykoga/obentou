# frozen_string_literal: true

module Obentou
  module Input
    # Encodes keys that have no sequence of their own together with their modifiers,
    # as "CSI 27 ; modifiers ; code ~". xterm calls it modifyOtherKeys, and tmux asks
    # for it with its option "extended-keys".
    #
    # Level 1 is for what a program could not tell apart otherwise, such as Ctrl and
    # Return. Level 2 is for every key with a modifier that does not just type.
    class ModifiedKeys
      CODES = { return: 13, tab: 9, escape: 27, backspace: 127 }.freeze
      # The signs that give a control character with Ctrl in every terminal.
      WELL_KNOWN = %r{\A[a-z2-8 /@\[\\\]^_`]\z}
      # Those of them that need Shift on a US keyboard.
      SHIFTED = /\A[@^_]\z/

      def initialize(level, alt_sends_escape: true)
        @level = level
        @alt_sends_escape = alt_sends_escape
      end

      # +sign+ is what a key without a name types. Returns nil when the key is sent
      # as always.
      def encode(press, sign)
        return if @level.zero?

        sign ? encode_sign(press, sign) : encode_named(press)
      end

      private

      def encode_named(press)
        code = CODES[press.key] or return
        return if press.modifiers.zero? || usual_sequence?(press) || (@level == 1 && known_key?(press))

        sequence(press.modifiers, code)
      end

      # As in xterm. Without extended keys, a program inside tmux would get nothing
      # at all for Ctrl and Backspace.
      def usual_sequence?(press)
        case press.key
        when :tab then press.modifiers == KeyPress::SHIFT
        when :backspace then press.ctrl? && !press.shift?
        end
      end

      def known_key?(press)
        press.modifiers == KeyPress::ALT || press.key == :backspace ||
          (press.key == :tab && press.modifiers == KeyPress::ALT | KeyPress::SHIFT)
      end

      def encode_sign(press, sign)
        alt = press.alt? && @alt_sends_escape
        return unless (alt || press.ctrl?) && sign.length == 1
        return if @level == 1 && (!press.ctrl? || sign.match?(press.shift? ? SHIFTED : WELL_KNOWN))

        modifiers = press.modifiers
        modifiers &= ~KeyPress::ALT unless alt
        # The sign tells it already. tmux would take "M-B" for another key with it.
        modifiers &= ~KeyPress::SHIFT unless press.ctrl?
        sequence(modifiers, sign.ord)
      end

      def sequence(modifiers, code) = "\e[27;#{modifiers + 1};#{code}~"
    end
  end
end
