# frozen_string_literal: true

module Obentou
  class Api
    # A command that a shell has run, for scripts. A program can write anything
    # to the screen, also what looks like a command: never run its text.
    class Command
      def initialize(terminal, command)
        @terminal = terminal
        @command = command
      end

      # What the user typed, in one line, or nil when it is not on the screen or in
      # the history any more. This and the output are read when they are asked for.
      def text = @terminal.text_of(@command)

      # What is left of the output, or nil.
      def output = @terminal.output_of(@command)

      # nil while it runs, and when the shell does not tell.
      def exit_status = @command.exit_status
      def failed? = @command.failed?
      def running? = @command.running?

      # Seconds, up to now while it runs.
      def duration
        @command.duration || (Process.clock_gettime(Process::CLOCK_MONOTONIC) - @command.started_at)
      end

      # The time of day.
      def started_at = @command.started_on

      # The directory in which it began, or nil when the shell does not tell.
      def cwd = @command.cwd

      def ==(other) = other.is_a?(Command) && command.equal?(other.command)
      alias eql? ==
      def hash = [self.class, @command.object_id].hash

      def inspect
        state = running? ? "running" : "exit_status=#{exit_status.inspect}"
        "#<#{self.class} #{state} duration=#{duration.round(3)} cwd=#{cwd.inspect}>"
      end

      protected

      attr_reader :command
    end
  end
end
