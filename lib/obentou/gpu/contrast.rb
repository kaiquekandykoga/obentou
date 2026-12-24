# frozen_string_literal: true

module Obentou
  module Gpu
    # Measures and chooses colors that can be told apart.
    module Contrast
      DARK_TEXT = 0x1B1A1F
      LIGHT_TEXT = 0xFFFFFF
      # The luminance between dark and light colors, by the contrast to black and to white.
      MIDDLE = 0.18
      LEAST_CONTRAST = 3
      LUMINANCE = { 16 => 0.2126, 8 => 0.7152, 0 => 0.0722 }.freeze

      private

      def dark?(color) = luminance(color) < MIDDLE

      # From 0 (black) to 1 (white), close to the definition of WCAG 2.
      def luminance(color)
        LUMINANCE.sum { |shift, weight| weight * ((((color >> shift) & 0xFF) / 255.0)**2.2) }
      end

      # From 1 (the same) to 21 (black and white).
      def contrast(one, other)
        low, high = [luminance(one), luminance(other)].minmax
        (high + 0.05) / (low + 0.05)
      end

      def text_on(color) = dark?(color) ? LIGHT_TEXT : DARK_TEXT

      # The preferred color of text, if it can be read on the background.
      def legible(preferred, background)
        contrast(preferred, background) >= LEAST_CONTRAST ? preferred : text_on(background)
      end
    end
  end
end
