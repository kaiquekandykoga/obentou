# frozen_string_literal: true

module Obentou
  module Gpu
    # What the renderer needs to know besides the terminal. Sizes are in
    # pixels, +time+ in milliseconds. +selection+ lists [row, column, cells]
    # and +preedit+ is text that an input method has not finished.
    View = Data.define(:width, :height, :padding, :selection, :cursor, :focused, :blink, :time, :preedit) do
      def initialize(width:, height:, padding: 0, selection: [], cursor: false, focused: true, blink: true, time: 0,
                     preedit: nil)
        super
      end
    end
  end
end
