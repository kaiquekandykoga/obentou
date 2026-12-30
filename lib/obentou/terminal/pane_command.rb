# frozen_string_literal: true

module Obentou
  class Terminal
    # A command that the user gave to a shell in a pane of tmux. The terminal does
    # not know where its text is. The names mean the same as those of Command.
    class PaneCommand
      attr_reader :pane, :text, :cwd, :exit_status, :started_at, :finished_at, :started_on

      # +text+ and +cwd+ are nil when unknown.
      def initialize(pane:, text:, cwd:, started_at:, started_on:)
        @pane = pane
        @text = text
        @cwd = cwd
        @started_at = started_at
        @started_on = started_on
      end

      def finish(time, status)
        @finished_at = time
        @exit_status = status
      end

      # Seconds, or nil while it runs.
      def duration = (finished_at - started_at if finished_at)
      def running? = finished_at.nil?
      def failed? = !running? && !exit_status.nil? && !exit_status.zero?
    end
  end
end
