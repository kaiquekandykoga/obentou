# frozen_string_literal: true

require_relative "color/names"

module Obentou
  # Colors are integers: 0xRRGGBB. In a Style, a color is nil (the default),
  # 0..255 (a palette index) or a direct color, which carries the DIRECT bit.
  module Color
    DIRECT = 1 << 24

    HEX = /\A#((?:\h{3}){1,4})\z/
    X11 = %r{\Argb:(\h{1,4})/(\h{1,4})/(\h{1,4})\z}i
    private_constant :HEX, :X11

    module_function

    def rgb(red, green, blue) = (red << 16) | (green << 8) | blue

    def direct(red, green, blue) = DIRECT | rgb(red & 0xFF, green & 0xFF, blue & 0xFF)

    def parse(spec)
      try_parse(spec) or raise ArgumentError, "invalid color: #{spec.inspect}"
    end

    def try_parse(spec)
      case spec
      when Integer then spec if spec.between?(0, 0xFFFFFF)
      when HEX then parse_hex(Regexp.last_match(1))
      when X11 then rgb(*Regexp.last_match.captures.map { |part| scale(part) })
      when String then NAMES[spec.delete(" ").downcase(:ascii)]
      end
    end

    def to_x11(color)
      parts = [color >> 16, color >> 8, color].map { |part| format("%<value>02x", value: part & 0xFF) * 2 }
      "rgb:#{parts.join("/")}"
    end

    # Mixes +amount+ (0.0..1.0) of +other+ into +color+.
    def blend(color, other, amount)
      [16, 8, 0].sum do |shift|
        from = (color >> shift) & 0xFF
        to = (other >> shift) & 0xFF
        (from + ((to - from) * amount)).round << shift
      end
    end

    # One to four digits for each part. As in X11, the first ones count most.
    def parse_hex(digits)
      parts = digits.scan(/.{#{digits.length / 3}}/)
      rgb(*parts.map { |part| (part * 2)[0, 2].hex })
    end
    private_class_method :parse_hex

    # As in X11, a part is a fraction of the highest number with its digits. That
    # gives 16 bits, and the first 8 of them count.
    def scale(part)
      (part.hex * 0xFFFF / ((16**part.length) - 1)) >> 8
    end
    private_class_method :scale
  end
end
