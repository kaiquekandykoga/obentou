# frozen_string_literal: true

module Obentou
  module Font
    # Draws the underlines that are not a plain rectangle. Each bitmap is one
    # cell wide and repeats without a seam.
    class Decorations
      NAMES = %i[curly dotted dashed].freeze

      def initialize(width, thickness)
        @width = width
        @thickness = thickness
      end

      def draw(name)
        height = name == :curly ? wave_height : @thickness
        pixels = Array.new(height) { |y| Array.new(@width) { |x| send(name, x, y) } }.flatten
        Bitmap.new(width: @width, height:, left: 0, top: 0, pixels: pixels.pack("C*"), color: false)
      end

      private

      def wave_height = (@thickness * 3) + 1

      def curly(x, y)
        middle = (wave_height - 1) / 2.0
        wave = middle + (Math.sin((x + 0.5) / @width * 2 * Math::PI) * (middle - (@thickness / 2.0)))
        distance = (y - wave).abs - (@thickness / 2.0)
        ((0.5 - distance).clamp(0.0, 1.0) * 255).round
      end

      # Stretches the dots, so that a whole number of dots and gaps fits.
      def dotted(x, _y)
        dots = [@width / (@thickness * 2), 1].max
        (x * dots * 2 / @width).even? ? 255 : 0
      end

      def dashed(x, _y)
        dash = [@width / 4, 1].max
        x.between?(dash, @width - dash - 1) ? 0 : 255
      end
    end
  end
end
