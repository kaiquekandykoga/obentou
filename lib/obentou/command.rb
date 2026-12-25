# frozen_string_literal: true

module Obentou
  # A command that the user gave to a shell, as its shell integration (OSC 133)
  # tells it. Positions are [absolute row, column], or nil when unknown: where the
  # prompt, the input and the output begin, and where the output ends.
  class Command
    attr_accessor :prompt, :input, :output, :finish, :exit_status, :started_at, :finished_at, :click
    # The directory of the terminal and the Time when the output began. The other
    # times are numbers of a clock that never goes back.
    attr_accessor :cwd, :started_on

    # +click+ tells how a click moves the cursor in the input: :line for the keys
    # of the cursor, :events for an event of the mouse, or nil.
    def initialize(prompt, click: nil)
      @prompt = prompt
      @click = click
      @input_cut = @output_cut = false
    end

    # Seconds, or nil while it runs.
    def duration = (finished_at - started_at if started_at && finished_at)

    def failed? = !finish.nil? && !exit_status.nil? && !exit_status.zero?
    def running? = !output.nil? && finish.nil?
    def at_prompt? = !input.nil? && output.nil? && finish.nil?

    # Whether the text at which the input or the output began was deleted, or any
    # row of the input erased. The position is then at the edge of what is left.
    def input_cut? = @input_cut
    def output_cut? = @output_cut

    # Tells the command that the text of a range of rows is about to be deleted.
    def cut(rows)
      @input_cut = true if @input && rows.cover?(@input[0])
      @output_cut = true if @output && rows.cover?(@output[0])
    end

    # Tells the command that a range of rows is blank now, while the cursor is at
    # the position +cursor+. Other text will come there: that of the command while
    # it runs, but nothing that belongs to a finished one.
    def erase(rows, cursor)
      start = [rows.begin, 0]
      @input_cut = true if input_in?(rows)
      if @output && rows.cover?(@output[0]) && @output != (@finish || cursor)
        @output_cut = true unless running? && @output == start
        @finish &&= start
      end
      move { |position| rows.cover?(position[0]) ? start : position }
    end

    # Tells the command that it goes on at the top of an empty screen, whose rows
    # are counted from 0 again. All that it had is gone.
    def restart
      cut(0..)
      move { [0, 0] }
    end

    # Replaces each known position by what the block returns for it.
    def move
      @prompt &&= yield(@prompt)
      @input &&= yield(@input)
      @output &&= yield(@output)
      @finish &&= yield(@finish)
    end

    private

    # An output at the start of a row leaves that row to itself.
    def input_in?(rows)
      return false unless @input && @output

      last = @output[1].zero? ? @output[0] - 1 : @output[0]
      @input[0] <= rows.end && [@input[0], last].max >= rows.begin
    end
  end
end
