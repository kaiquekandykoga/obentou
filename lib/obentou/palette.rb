# frozen_string_literal: true

module Obentou
  # The live colors of a terminal. Programs can change them, and reset them to
  # the values of the current theme.
  class Palette
    CUBE_LEVELS = [0, 95, 135, 175, 215, 255].freeze
    CUBE = CUBE_LEVELS.product(CUBE_LEVELS, CUBE_LEVELS).map { |levels| Color.rgb(*levels) }.freeze
    GRAYS = Array.new(24) { |index| Color.rgb(*([8 + (index * 10)] * 3)) }.freeze
    SPECIAL = %i[foreground background cursor selection].freeze

    attr_reader :version, :theme, :reversed, *SPECIAL

    def initialize(theme = Theme.default)
      @version = 0
      @reversed = false
      apply(theme)
    end

    def apply(theme)
      @theme = theme
      @colors = theme.ansi + CUBE + GRAYS
      SPECIAL.each { |name| instance_variable_set(:"@#{name}", default(name)) }
      touch
    end

    # Reverse video. As in xterm, the default colors trade places, and programs
    # that ask for them or set them get the one that is shown.
    def reversed=(reversed)
      return if reversed == @reversed

      @reversed = reversed
      @foreground, @background = @background, @foreground
      touch
    end

    def [](index) = @colors[index]

    def []=(index, color)
      @colors[index] = color
      touch
    end

    SPECIAL.each do |name|
      define_method(:"#{name}=") do |color|
        instance_variable_set(:"@#{name}", color)
        touch
      end
    end

    # Restores a palette index or one of the SPECIAL colors.
    def reset(key)
      if key.is_a?(Symbol)
        public_send(:"#{key}=", default(key))
      else
        self[key] = (@theme.ansi + CUBE + GRAYS)[key]
      end
    end

    def reset_indexed
      @colors = @theme.ansi + CUBE + GRAYS
      touch
    end

    def resolve(color, default)
      return default unless color

      color < Color::DIRECT ? @colors[color] : color & 0xFFFFFF
    end

    private

    # The color of the theme that is shown under +name+.
    def default(name)
      name = { foreground: :background, background: :foreground }.fetch(name, name) if @reversed
      @theme.public_send(name)
    end

    def touch = @version += 1
  end
end
