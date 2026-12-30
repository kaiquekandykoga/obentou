# frozen_string_literal: true

module Obentou
  class Api
    # A command that a shell has run, for scripts. A program can write anything
    # to the screen, also what looks like a command: never run its text.
    class Command
      # What the terminal knows, without the wrapping: the commands of its shell and
      # of those in the panes of tmux, oldest first.
      def self.known(terminal)
        panes = terminal.pane_commands
        return terminal.commands if panes.empty?

        (terminal.commands + panes).sort_by.with_index { |command, index| [command.started_at, index] }
      end

      # Returns anything else as it is.
      def self.wrap(terminal, value)
        case value
        when Obentou::Command, Terminal::PaneCommand then new(terminal, value)
        else value
        end
      end

      def initialize(terminal, command)
        @terminal = terminal
        @command = command
      end

      # What the user typed, in one line, or nil when it is not on the screen or in
      # the history any more. This and the output are read when they are asked for.
      def text = @terminal.text_of(@command)

      # What is left of the output, or nil. Only tmux has that of a command in a pane.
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

      # The pane of tmux in which it was run, such as "%3", or nil. When its shell is
      # replaced or killed, nobody tells the end of a command: it seems to run on.
      def pane = (@command.pane if @command.is_a?(Terminal::PaneCommand))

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
