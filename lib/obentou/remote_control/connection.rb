# frozen_string_literal: true

module Obentou
  module RemoteControl
    # A client of the server. It either sends a line, waits for the terminal, or
    # reads its answer, and there is a limit for the time that it takes. Nothing
    # here blocks.
    class Connection
      READ_SIZE = 64 * 1024
      LIMIT = Protocol::REQUEST_LIMIT

      # When the client has to be done, or nil while it waits for the terminal.
      attr_reader :deadline

      def initialize(io, silence:, line_time:)
        @io = io
        @silence = silence
        @line_time = line_time
        @input = "".b
        @searched = 0
        @output = "".b
        @waiting = false
        @input_ended = false
        @ending = false
        expect_line
      end

      def to_io = @io
      def reads? = !@waiting && !writes? && !@input_ended
      def writes? = !@output.empty?

      # Nothing more can come from the client, and nothing is left to do for it.
      def finished? = !@waiting && !writes? && (@ending || (@input_ended && @input.empty?))

      def read
        chunk = @io.read_nonblock(READ_SIZE, exception: false)
        return if chunk == :wait_readable
        return @input_ended = true if chunk.nil?

        started = @input.empty?
        @input << chunk
        expect_line if started
      end

      # Returns the next line, or nil. Its answer has to come before the one that
      # follows. Of a line that is longer than the limit, this is only a part.
      def take_line
        return if @waiting || writes? || @ending

        line = next_line or return
        @waiting = true
        @deadline = nil
        line
      end

      def answer(line)
        @waiting = false
        @output << line
        @deadline = Connection.now + @silence
      end

      # The rest of a line that is too long is not worth reading.
      def end_with(line)
        answer(line)
        @ending = true
        @input.clear
      end

      def write
        written = @io.write_nonblock(@output, exception: false)
        return if written == :wait_writable

        @output = @output.byteslice(written..)
        expect_line unless writes?
      end

      def close = @io.close

      def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      private

      # A line that has begun has to come to its end, however busy the client is.
      def expect_line
        @deadline = Connection.now + (@input.empty? ? @silence : @line_time)
      end

      # What was searched is not searched again, as a line can come byte by byte.
      def next_line
        size = @input.index("\n", @searched)&.succ || (@input.bytesize if last_line? || @input.bytesize > LIMIT)
        @searched = size ? 0 : @input.bytesize
        @input.slice!(0, size) if size
      end

      # The end of the input also ends a line.
      def last_line? = @input_ended && !@input.empty?
    end
  end
end
