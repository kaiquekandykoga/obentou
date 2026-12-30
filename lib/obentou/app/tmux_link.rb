# frozen_string_literal: true

module Obentou
  class App
    # Asks tmux in the background, as an answer takes some time and can take up to
    # a second. There is one job at a time, and no thread while there is none.
    class TmuxLink
      # Jobs that can wait: a key that is held asks faster than a stuck tmux answers.
      LIMIT = 4

      # The block is called, from another thread, when there is a result.
      def initialize(&notify)
        @notify = notify
        @jobs = []
        @results = Thread::Queue.new
      end

      # Runs +work+ in another thread, and +done+ with its result in +step+. The
      # result is nil when the work fails. Returns false when too much waits already.
      def run(work, &done)
        return false if @jobs.size >= LIMIT

        @jobs << [work, done]
        start if @jobs.one?
        true
      end

      def result? = !@results.empty?

      # Called in every round of the main loop.
      def step
        return unless result?

        result = @results.pop
        _, done = @jobs.shift
        start if @jobs.any?
        done.call(result)
      end

      # Waits for the result of the block, but not longer than +limit+ seconds.
      def ask_now(limit, &work)
        thread = Thread.new { attempt(work) }
        thread.value if thread.join(limit)
      ensure
        thread&.kill&.join
      end

      def close
        @jobs.clear
        @thread&.kill&.join
        @results.clear
      end

      private

      def start
        work, = @jobs.first
        @thread = Thread.new do
          @results << attempt(work)
          @notify.call
        end
      end

      def attempt(work)
        work.call
      rescue StandardError
        nil
      end
    end
  end
end
