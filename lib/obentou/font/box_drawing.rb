# frozen_string_literal: true

module Obentou
  module Font
    # Draws line, block and Powerline characters to the size of the cell, so
    # that they connect to their neighbours in any font.
    class BoxDrawing
      # The arms of U+2500..U+257F: left, up, right and down, where 1 is a
      # light line, 2 a heavy one and 3 a double one. Those with "...." have no arms.
      ARMS = %w[
        1010 2020 0101 0202 .... .... .... .... .... .... .... .... 0011 0021 0012 0022
        1001 2001 1002 2002 0110 0120 0210 0220 1100 2100 1200 2200 0111 0121 0211 0112
        0212 0221 0122 0222 1101 2101 1201 1102 1202 2201 2102 2202 1011 2011 1021 2021
        1012 2012 1022 2022 1110 2110 1120 2120 1210 2210 1220 2220 1111 2111 1121 2121
        1211 1112 1212 2211 1221 2112 1122 2221 2122 2212 1222 2222 .... .... .... ....
        3030 0303 0031 0013 0033 3001 1003 3003 0130 0310 0330 3100 1300 3300 0131 0313
        0333 3101 1303 3303 3031 1013 3033 3130 1310 3330 3131 1313 3333 .... .... ....
        .... .... .... .... 1000 0100 0010 0001 2000 0200 0020 0002 1020 0102 2010 0201
      ].freeze
      # Codepoint => number of dashes, direction, weight.
      DASHES = {
        0x2504 => [3, :across, 1], 0x2505 => [3, :across, 2], 0x2506 => [3, :down, 1], 0x2507 => [3, :down, 2],
        0x2508 => [4, :across, 1], 0x2509 => [4, :across, 2], 0x250A => [4, :down, 1], 0x250B => [4, :down, 2],
        0x254C => [2, :across, 1], 0x254D => [2, :across, 2], 0x254E => [2, :down, 1], 0x254F => [2, :down, 2]
      }.freeze
      # Rounded corners: the sides, as signs, where their two ends are.
      ARCS = { 0x256D => [1, 1], 0x256E => [-1, 1], 0x256F => [-1, -1], 0x2570 => [1, -1] }.freeze
      # Diagonal lines: the ends of each at the top of the cell, 0 for the left one and 1 for the right one.
      DIAGONALS = { 0x2571 => [1], 0x2572 => [0], 0x2573 => [0, 1] }.freeze
      # Quadrants of U+2596..U+259F: upper left, upper right, lower left, lower right.
      QUADRANTS = %w[0010 0001 1000 1011 1001 1110 1101 0100 0110 0111].freeze
      SHADES = { 0x2591 => 64, 0x2592 => 128, 0x2593 => 191 }.freeze
      POWERLINE = (0xE0B0..0xE0B3)
      # Samples per pixel side for shapes that are not made of rectangles.
      SAMPLES = 4

      def self.covers?(code)
        case code
        when 0x2500..0x259F, POWERLINE then true
        else false
        end
      end

      def initialize(width, height)
        @width = width
        @height = height
        @light = [(width / 8.0).round, 1].max
      end

      def draw(code)
        @pixels = "\0".b * (@width * @height)
        case code
        when 0x2580..0x259F then draw_block(code)
        when POWERLINE then draw_powerline(code)
        when *DASHES.keys then draw_dashes(*DASHES[code])
        when *ARCS.keys then draw_arc(*ARCS[code])
        when *DIAGONALS.keys then draw_diagonals(DIAGONALS[code])
        else draw_arms(ARMS[code - 0x2500].chars.map(&:to_i))
        end
        Bitmap.new(width: @width, height: @height, left: 0, top: 0, pixels: @pixels, color: false)
      end

      private

      def fill(left, top, right, bottom, value = 255)
        left = left.clamp(0, @width)
        width = right.clamp(0, @width) - left
        return unless width.positive?

        row = value.chr * width
        top.clamp(0, @height).upto(bottom.clamp(0, @height) - 1) do |y|
          @pixels.bytesplice((y * @width) + left, width, row)
        end
      end

      # -- Lines -----------------------------------------------------------

      def thickness(weight) = weight == 2 ? @light * 2 : @light

      # The first pixel of a centered line.
      def center(size, thickness) = (size - thickness) / 2

      def draw_arms(arms)
        doubles = arms.each_index.select { |side| arms[side] == 3 }
        doubles.each { |side| fill_arm(side, @light * 3, crossing(arms, side).include?(3) ? @light * 3 : @light) }
        # Only then hollow them out: an arm must not cover the gap of another.
        doubles.each { |side| fill_arm(side, @light, @light, 0) } # rubocop:disable Style/CombinableLoops
        # Light first, so that heavy arms cover the center.
        singles = arms.each_index.select { |side| arms[side].between?(1, 2) }
        singles.sort_by { |side| arms[side] }.each do |side|
          fill_arm(side, thickness(arms[side]), reach(arms, side))
        end
      end

      def crossing(arms, side) = [arms[(side + 1) % 4], arms[(side + 3) % 4]]

      # How far a single arm goes, as the width of the line it has to cover. A
      # negative width stops short of that line.
      def reach(arms, side)
        crossing = crossing(arms, side)
        opposite = arms[(side + 2) % 4]
        return -@light if crossing == [3, 3] && opposite.zero?
        return @light * 3 if crossing.include?(3)

        thickness([*crossing, opposite].max)
      end

      # Sides: 0 left, 1 up, 2 right, 3 down.
      def fill_arm(side, thickness, reach, value = 255)
        across = side.even?
        length = across ? @width : @height
        from = center(across ? @height : @width, thickness)
        to = from + thickness
        near = center(length, reach.abs)
        far = near + reach.abs
        near, far = far, near if reach.negative?
        first, last = side < 2 ? [0, far] : [near, length]
        across ? fill(first, from, last, to, value) : fill(from, first, to, last, value)
      end

      def draw_dashes(count, direction, weight)
        across = direction == :across
        length = across ? @width : @height
        from = center(across ? @height : @width, thickness(weight))
        to = from + thickness(weight)
        # A dash and its gap need a pixel each: small cells have fewer dashes, or a solid line.
        count = (length / 2).clamp(1, count)
        gap = [length / (count * 4), 1].max.clamp(0, length - 1)
        count.times do |index|
          first = (index * length / count) + (gap / 2)
          last = ((index + 1) * length / count) - (gap - (gap / 2))
          across ? fill(first, from, last, to) : fill(from, first, to, last)
        end
      end

      # A quarter of a circle as large as the cell allows, and straight rests.
      def draw_arc(side_x, side_y)
        line_x = center(@width, @light)
        line_y = center(@height, @light)
        middle_x = line_x + (@light / 2.0)
        middle_y = line_y + (@light / 2.0)
        edge_x = side_x.positive? ? @width : 0
        edge_y = side_y.positive? ? @height : 0
        radius = [(edge_x - middle_x).abs, (edge_y - middle_y).abs].min
        center_x = middle_x + (side_x * radius)
        center_y = middle_y + (side_y * radius)
        sample do |x, y|
          (Math.hypot(x - center_x, y - center_y) - radius).abs <= @light / 2.0 &&
            (x - center_x) * side_x <= 0 && (y - center_y) * side_y <= 0
        end
        # The ends of the curve are blurred: at the edges, make them equal to a straight line.
        clear_edges(side_x, side_y)
        left, right = rest(center_x, edge_x)
        top, bottom = rest(center_y, edge_y)
        fill(left, line_y, right, line_y + @light)
        fill(line_x, top, line_x + @light, bottom)
      end

      # From the end of the curve to the edge of the cell: at least the pixel at the edge.
      def rest(center, edge)
        edge.zero? ? [0, [center.round, 1].max] : [[center.round, edge - 1].min, edge]
      end

      def clear_edges(side_x, side_y)
        column = side_x.positive? ? @width - 1 : 0
        row = side_y.positive? ? @height - 1 : 0
        fill(column, 0, column + 1, @height, 0)
        fill(0, row, @width, row + 1, 0)
      end

      # The middle of each line goes through two corners of the cell.
      def draw_diagonals(ends)
        reach = @light / 2.0 * Math.hypot(@width, @height)
        sample do |x, y|
          ends.any? { |top| (((top.zero? ? x : @width - x) * @height) - (y * @width)).abs <= reach }
        end
      end

      # -- Areas -----------------------------------------------------------

      def draw_block(code)
        eighths = ->(length, count) { [(length * count / 8.0).round, 1].max }
        case code
        when 0x2580 then fill(0, 0, @width, eighths.call(@height, 4))
        when 0x2584 then fill(0, eighths.call(@height, 4), @width, @height)
        when 0x2581..0x2588 then fill(0, @height - eighths.call(@height, code - 0x2580), @width, @height)
        when 0x2589..0x258F then fill(0, 0, eighths.call(@width, 0x2590 - code), @height)
        when 0x2590 then fill(eighths.call(@width, 4), 0, @width, @height)
        when 0x2591..0x2593 then fill(0, 0, @width, @height, SHADES[code])
        when 0x2594 then fill(0, 0, @width, eighths.call(@height, 1))
        when 0x2595 then fill(@width - eighths.call(@width, 1), 0, @width, @height)
        else draw_quadrants(QUADRANTS[code - 0x2596])
        end
      end

      def draw_quadrants(quadrants)
        x = (@width / 2.0).round
        y = (@height / 2.0).round
        areas = [[0, 0, x, y], [x, 0, @width, y], [0, y, x, @height], [x, y, @width, @height]]
        areas.zip(quadrants.chars) { |area, used| fill(*area) if used == "1" }
      end

      def draw_powerline(code)
        mirrored = code >= 0xE0B2
        outline = code.odd?
        slope = @width.fdiv(@height / 2.0)
        thickness = @light * Math.hypot(1, slope)
        sample do |x, y|
          x = @width - x if mirrored
          border = @width - ((y - (@height / 2.0)).abs * slope)
          outline ? x.between?(border - thickness, border) : x <= border
        end
      end

      # Sets every pixel to the share of its samples that are in the shape.
      def sample
        total = SAMPLES * SAMPLES
        offsets = Array.new(SAMPLES) { |index| (index + 0.5) / SAMPLES }
        @height.times do |y|
          @width.times do |x|
            hits = offsets.sum { |dy| offsets.count { |dx| yield(x + dx, y + dy) } }
            @pixels.setbyte((y * @width) + x, hits * 255 / total) if hits.positive?
          end
        end
      end
    end
  end
end
