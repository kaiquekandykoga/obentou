# frozen_string_literal: true

module Obentou
  module Graphics
    # An image shown on the grid. +row+ is an absolute line number (see
    # Screen#base), so a placement moves together with the text around it.
    Placement = Struct.new(:image, :row, :col, :cols, :rows, :source, :width, :height, :offset_x, :offset_y,
                           :z, :id, keyword_init: true) do
      def initialize(**)
        super
        self.z ||= 0
        self.id ||= 0
        self.offset_x ||= 0
        self.offset_y ||= 0
      end

      def last_row = row + rows - 1

      def covers?(rows) = row <= rows.end && last_row >= rows.begin
    end
  end
end
