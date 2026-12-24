# frozen_string_literal: true

module Obentou
  # Applies "Select Graphic Rendition" parameters to a style.
  module Sgr
    SET = { 1 => Style::BOLD, 2 => Style::FAINT, 3 => Style::ITALIC, 5 => Style::BLINK, 6 => Style::BLINK,
            7 => Style::INVERSE, 8 => Style::HIDDEN, 9 => Style::STRIKE, 53 => Style::OVERLINE }.freeze
    CLEAR = { 22 => Style::BOLD | Style::FAINT, 23 => Style::ITALIC, 25 => Style::BLINK, 27 => Style::INVERSE,
              28 => Style::HIDDEN, 29 => Style::STRIKE, 55 => Style::OVERLINE }.freeze
    EXTENDED = { 38 => :fg, 48 => :bg, 58 => :underline_color }.freeze
    UNDERLINES = (0..5)

    class << self
      def apply(style, params)
        attributes = style.to_h
        parts = params.split(";", -1)
        parts << "" if parts.empty?
        apply_part(attributes, parts.shift, parts) until parts.empty?
        attributes == Style::DEFAULT.to_h ? Style::DEFAULT : Style.new(**attributes)
      end

      # The parameters that make +style+ out of the default one, as xterm reports
      # them. Its link and the mark of a prompt have no parameter.
      def describe(style)
        codes = SET.filter_map { |code, flag| code if style.flags.anybits?(flag) && code != 6 }
        codes << (style.underline == 1 ? 4 : "4:#{style.underline}") if style.underline.positive?
        codes << describe_color(style.fg, 38, 30, 90) << describe_color(style.bg, 48, 40, 100)
        codes << describe_color(style.underline_color, 58)
        [0, *codes.compact].join(";")
      end

      private

      # The first 16 colors have codes of their own, except for underlines.
      def describe_color(color, code, dark = nil, bright = nil)
        return unless color
        return "#{code}:2::#{[16, 8, 0].map { |shift| (color >> shift) & 0xFF }.join(":")}" if color >= Color::DIRECT
        return "#{code}:5:#{color}" if dark.nil? || color > 15

        color < 8 ? dark + color : bright + color - 8
      end

      def apply_part(attributes, part, rest)
        code, *sub = part.split(":", -1)
        code = code.to_i
        if EXTENDED.key?(code)
          color = sub.empty? ? take_color(rest) : colon_color(sub)
          attributes[EXTENDED[code]] = color if color
        elsif code == 4
          shape = sub.empty? ? 1 : sub[0].to_i
          attributes[:underline] = shape if UNDERLINES.cover?(shape)
        elsif sub.empty? # Parts that an attribute does not have make it unknown.
          apply_code(attributes, code)
        end
      end

      def apply_code(attributes, code)
        case code
        when 0 then attributes.merge!(Style::DEFAULT.to_h.except(:link), flags: attributes[:flags] & Style::PROMPT)
        when 21 then attributes[:underline] = 2
        when 24 then attributes[:underline] = 0
        when 30..37 then attributes[:fg] = code - 30
        when 39 then attributes[:fg] = nil
        when 40..47 then attributes[:bg] = code - 40
        when 49 then attributes[:bg] = nil
        when 59 then attributes[:underline_color] = nil
        when 90..97 then attributes[:fg] = code - 82
        when 100..107 then attributes[:bg] = code - 92
        else apply_flag(attributes, code)
        end
      end

      def apply_flag(attributes, code)
        attributes[:flags] |= SET[code] if SET.key?(code)
        attributes[:flags] &= ~CLEAR[code] if CLEAR.key?(code)
      end

      # 38;5;n and 38;2;r;g;b: the color is spread over the next parameters. Like
      # xterm, this also understands 38;5:n and 38;2:r:g:b.
      def take_color(rest)
        kind = rest.shift.to_s
        return colon_color(kind.split(":", -1)) if kind.include?(":")

        case kind.to_i
        when 5 then indexed(rest.shift)
        when 2 then direct(rest.shift(3))
        end
      end

      # 38:5:n, 38:2:r:g:b and 38:2:space:r:g:b.
      def colon_color(sub)
        case sub[0].to_i
        when 5 then indexed(sub[1])
        when 2 then direct(sub.length > 4 ? sub[2, 3] : sub[1, 3])
        end
      end

      def indexed(value)
        index = value&.to_i
        index if index&.between?(0, 255)
      end

      def direct(values)
        values = values.map(&:to_i)
        Color.direct(*values) if values.length == 3 && values.all? { |value| value.between?(0, 255) }
      end
    end
  end
end
