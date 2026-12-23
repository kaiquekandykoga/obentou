# frozen_string_literal: true

module Obentou
  module Gpu
    # What the renderer needs to know besides the terminal. Sizes are in
    # pixels, +time+ in milliseconds. +selection+ lists [row, column, cells]
    # and +preedit+ is text that an input method has not finished: it is at the
    # cursor of the bar, or without a bar at the one of the terminal.
    #
    # The others lie over the terminal, in cells of what is visible:
    # highlights:: [row, column, cells, :match or :current] of a search
    # labels::     [row, column, text, :hint or :note]
    # bar::        [text, column of its cursor or nil], in place of the last row
    # list::       [text, note or nil, :item or :chosen] from top to bottom, above
    #              the bar or in its place. Entries that do not fit are left out
    #              from the top, and a note when its text needs the room.
    # marks::      [row, :failed or :succeeded], beside a row
    # progress::   [:normal, :error, :paused or :indeterminate, percent or nil]
    #
    # +status+ is the text of a row below the grid, which the height has to have
    # room for. It is empty for an empty row, and nil for none.
    View = Data.define(:width, :height, :padding, :selection, :cursor, :focused, :blink, :time, :preedit,
                       :highlights, :labels, :bar, :list, :status, :marks, :progress) do
      def initialize(width:, height:, padding: 0, selection: [], cursor: false, focused: true, blink: true, time: 0,
                     preedit: nil, highlights: [], labels: [], bar: nil, list: [], status: nil, marks: [],
                     progress: nil)
        super
      end
    end
  end
end
