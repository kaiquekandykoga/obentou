# frozen_string_literal: true

module Obentou
  module Input
    # Reports the mouse to programs that asked for it.
    module MouseEncoder
      BUTTONS = {
        left: 0, middle: 1, right: 2, nil => 3, wheel_up: 64, wheel_down: 65, wheel_left: 66, wheel_right: 67
      }.freeze
      MOTION = 32
      RELEASE = 3
      WHEEL = %i[wheel_up wheel_down wheel_left wheel_right].freeze
      # The old format has one byte per coordinate.
      OLD_FORMAT_LIMIT = 222

      class << self
        # +action+ is :down, :up or :move; +x+ and +y+ are cells from zero.
        # With +pixels+, they are pixels from zero, and the format is always the
        # new one. Returns nil when the program does not want the event.
        def encode(action, button, x, y, tracking:, sgr:, modifiers: 0, pixels: false)
          return unless wanted?(action, button, tracking)

          code = BUTTONS.fetch(button)
          code += modifier_bits(modifiers) unless tracking == :mouse_press
          code += MOTION if action == :move
          return "\e[<#{code};#{x.floor + 1};#{y.floor + 1}#{action == :up ? "m" : "M"}" if sgr || pixels
          return if x > OLD_FORMAT_LIMIT || y > OLD_FORMAT_LIMIT

          code = (code & ~3) | RELEASE if action == :up
          "\e[M".b + [code + 32, x + 33, y + 33].pack("C3")
        end

        private

        def wanted?(action, button, tracking)
          case tracking
          when nil then false
          when :mouse_press then action == :down && !WHEEL.include?(button)
          when :mouse_click then action != :move
          when :mouse_drag then action != :move || !button.nil?
          else true
          end
        end

        def modifier_bits(modifiers)
          { KeyPress::SHIFT => 4, KeyPress::ALT => 8, KeyPress::CTRL => 16 }.sum do |modifier, bit|
            modifiers.anybits?(modifier) ? bit : 0
          end
        end
      end
    end
  end
end
