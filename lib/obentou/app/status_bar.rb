# frozen_string_literal: true

module Obentou
  class App
    # The text of the row below the terminal, which a script gives. It is asked
    # once a second, and soon after something that it can depend on has changed.
    class StatusBar
      INTERVAL = 1
      # Seconds between two runs at least, because a program can change its title
      # with every line that it writes.
      PAUSE = 0.1

      # When the block has to run again, or nil without one.
      attr_reader :time

      def initialize(app)
        @app = app
      end

      # Takes the block of a configuration, which can be nil. The old text stays
      # until the new block has given one.
      def use(block)
        @block = block
        @problem = nil
        @text = nil unless block
        @time = block && 0
        @last = -PAUSE
      end

      # As in Gpu::View: nil without a status bar.
      def text = (@text || "" if @block)
      # How many rows of the window it takes.
      def rows = @block ? 1 : 0

      # Something has changed.
      def change
        @time = [@time, @last + PAUSE].min if @block
      end

      # Runs the block when it is time. Returns true when there is another text.
      def step(now)
        return false if @time.nil? || now < @time

        @last = now
        @time = now + INTERVAL
        before = text
        @problem = @app.guard("status bar", known: @problem) { @text = ask } || @problem
        text != before
      end

      private

      def ask = Input::PlainText.first_line(@block.call(@app.api))
    end
  end
end
