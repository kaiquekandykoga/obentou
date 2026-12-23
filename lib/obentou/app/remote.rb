# frozen_string_literal: true

module Obentou
  class App
    # Does what other programs ask for through the socket, when the configuration
    # allows it. Without that, there is neither a socket nor a thread.
    class Remote
      # Seconds of a round of the main loop. Clients can ask without a pause.
      BUDGET = 0.006

      # Where the socket is, or would be. It stays the same when a script changes
      # the environment, because the programs that run already know it.
      attr_reader :path

      # The block is called, from another thread, when there is a request.
      def initialize(app, &notify)
        @app = app
        @notify = notify
        @path = RemoteControl.path
      end

      # Starts or ends the server, or leaves it as it is. Returns a message when it
      # cannot start: the next call tries it again.
      def use(enabled)
        enabled ? @server ||= RemoteControl::Server.new(@path, &@notify) : close
        nil
      rescue Error, LoadError => e # Some systems have parts of Ruby's library in other packages.
        e.message
      end

      def request? = @server ? @server.request? : false

      # Handles what has come, as long as there is time. What scripts do meanwhile
      # can end the server.
      def step
        deadline = now + BUDGET
        while (request = @server&.take)
          handle(request)
          break if now > deadline
        end
      end

      def close
        @server&.close
        @server = nil
      end

      private

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      # The client always gets an answer. Its own mistakes are no news for the user.
      def handle(request)
        problem = @app.guard("request") do
          request.answer(RemoteControl::Commands.run(@app.api, request.command, request.arguments))
        rescue Error => e
          request.refuse(e.message)
        end
        request.refuse(problem.lines.first.to_s.chomp) if problem
      end
    end
  end
end
