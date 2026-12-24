# frozen_string_literal: true

# The thread cannot load them later when too many files are open.
require_relative "protocol"
require_relative "connection"
require_relative "request"
require_relative "socket_file"

module Obentou
  module RemoteControl
    # Takes the requests of the clients. One thread moves the bytes of all of
    # them, so neither the terminal nor a client waits for another client.
    class Server
      CONNECTIONS = 16
      # In seconds: how long a client can be silent or take to read its answer,
      # and how long it can take to send a line.
      SILENCE = 30
      LINE_TIME = 10
      # A connection that cannot be accepted can stay in the queue of the system,
      # which would report it all the time.
      PAUSE = 0.2

      # The block is called, from another thread, when a request has come.
      def initialize(path, silence: SILENCE, line_time: LINE_TIME, &notify)
        @limits = { silence:, line_time: }
        @notify = notify
        @requests = Thread::Queue.new
        @answers = Thread::Queue.new
        @connections = []
        @accepts_at = 0
        @wake, @wake_signal = open_pipe(path)
        @file = SocketFile.new(path)
        @thread = Thread.new { serve }.tap { |thread| thread.name = "remote control" }
      rescue Error
        [@wake, @wake_signal].compact.each(&:close)
        raise
      end

      # The next request, or nil when there is none.
      def take = @requests.pop(timeout: 0)
      def request? = !@requests.empty?

      def close
        end_thread
        @requests.clear
        @file.close
        [*@connections, @wake, @wake_signal].each(&:close)
      end

      private

      # The thread waits for the clients and for this, which wakes it up.
      def open_pipe(path)
        IO.pipe
      rescue SystemCallError => e
        raise Error, "cannot listen at #{path}: #{e.class.new.message}"
      end

      def end_thread
        @thread.kill.join
      rescue StandardError
        nil # It has failed before, and Ruby has reported it.
      end

      def serve
        loop do
          readable, writable = wait
          accept if readable.include?(@file.server)
          each_connection(readable & @connections, &:read)
          each_connection(writable, &:write)
          pass_answers
          each_connection(@connections.dup) { |connection| handle(connection) }
        end
      end

      def wait
        now = Connection.now
        accepts_at = @accepts_at if @accepts_at > now
        sources = [@wake, (@file.server unless accepts_at), *@connections.select(&:reads?)].compact
        deadline = [accepts_at, *@connections.map(&:deadline)].compact.min
        IO.select(sources, @connections.select(&:writes?), nil, deadline && [deadline - now, 0].max) || [[], []]
      end

      def accept
        io = @file.server.accept_nonblock(exception: false)
        return if io == :wait_readable
        return reject(io) if @connections.size >= CONNECTIONS

        @connections << Connection.new(io, **@limits)
      rescue SystemCallError # For example, too many files are open.
        @accepts_at = Connection.now + PAUSE
      end

      def reject(io)
        io.write_nonblock(refusal("there are too many connections"), exception: false)
      rescue SystemCallError
        nil # It is gone already.
      ensure
        io.close
      end

      # Goes on without a client that is gone.
      def each_connection(connections)
        connections.each do |connection|
          yield connection
        rescue SystemCallError, IOError
          drop(connection)
        end
      end

      def drop(connection)
        @connections.delete(connection)
        connection.close
      end

      def pass_answers
        @wake.read_nonblock(1024, exception: false)
        while (connection, line = @answers.pop(timeout: 0)) do connection.answer(line) end
      end

      def handle(connection)
        line = connection.take_line
        receive(connection, line) if line
        drop(connection) if connection.finished? || connection.deadline&.<(Connection.now)
      end

      def receive(connection, line)
        if line.delete_suffix("\n").bytesize > Protocol::REQUEST_LIMIT
          return connection.end_with(refusal("a request has at most #{Protocol::REQUEST_LIMIT} bytes"))
        end

        @requests << Request.new(*Protocol.read_request(line)) { |answer| send_answer(connection, answer) }
        @notify&.call
      rescue Error => e
        connection.answer(refusal(e.message))
      end

      def refusal(message) = Protocol.write({ ok: false, error: message })

      # Called by the thread that has the answer.
      def send_answer(connection, line)
        @answers << [connection, line]
        @wake_signal.write_nonblock(".", exception: false)
      rescue SystemCallError, IOError
        nil # The server is closed.
      end
    end
  end
end
