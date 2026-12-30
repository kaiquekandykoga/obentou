# frozen_string_literal: true

module Obentou
  module Tmux
    # A program that gives a short answer soon, or is ended.
    class Subprocess
      # Seconds.
      LIMIT = 1.0
      OUTPUT_LIMIT = 1024 * 1024
      READ_SIZE = 16 * 1024
      PAUSE = 0.002
      # They would lead tmux to another server and pane than the arguments.
      HIDDEN_VARIABLES = %w[TMUX TMUX_PANE].freeze

      # Returns what the program prints, or nil when it fails.
      def self.output(command, limit: LIMIT) = new(command, limit).output

      def initialize(command, limit)
        @command = command
        @deadline = now + limit
      end

      def output
        start
        text = read_all
        text.force_encoding(Encoding::UTF_8).scrub if text && success?
      rescue SystemCallError, IOError, ArgumentError
        nil
      ensure
        stop
        @reader&.close
      end

      private

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      def start
        @reader, writer = IO.pipe(binmode: true)
        program, *arguments = @command
        @pid = Process.spawn(environment, [program, program], *arguments,
                             in: File::NULL, out: writer, err: File::NULL, unsetenv_others: true)
      ensure
        writer&.close
      end

      # A copy: other threads can start programs at the same time.
      def environment
        (defined?(Bundler) ? Bundler.unbundled_env : ENV.to_h).except(*HIDDEN_VARIABLES)
      end

      # Returns nil when there is too much, or it takes too long.
      def read_all
        text = "".b
        while text.bytesize <= OUTPUT_LIMIT && @reader.wait_readable([@deadline - now, 0].max)
          chunk = @reader.read_nonblock(READ_SIZE, exception: false)
          return text unless chunk

          text << chunk unless chunk == :wait_readable
          return if now > @deadline
        end
      end

      # A program can close its output long before it ends.
      def success?
        until reap(Process::WNOHANG)
          return false if now > @deadline

          sleep PAUSE
        end
        @status.success?
      end

      def stop
        return unless @pid

        Process.kill(:KILL, @pid)
        reap
      rescue SystemCallError
        nil
      end

      # Its number can belong to another program afterwards.
      def reap(flags = 0)
        pid, @status = Process.wait2(@pid, flags)
        @pid = nil if pid
        pid
      rescue Errno::ECHILD
        @pid = nil
        raise
      end
    end
  end
end
