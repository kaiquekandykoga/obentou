# frozen_string_literal: true

require "json"
require "socket"

module Obentou
  module RemoteControl
    # Asks a terminal that runs in another process.
    class Client
      # Seconds without a sign of the terminal.
      PATIENCE = 10
      READ_SIZE = 64 * 1024
      RETRY = 0.05

      def initialize(path, patience: PATIENCE)
        @path = path
        @patience = patience
      end

      # Returns the result, or raises an Error with the message of the terminal.
      def call(command, arguments = {})
        answer = JSON.parse(exchange(Protocol.write({ command:, arguments: })))
        raise Error, answer["error"] unless answer["ok"]

        answer["result"]
      rescue JSON::ParserError
        raise Error, "the terminal gave an answer that is not valid JSON"
      end

      private

      def exchange(line)
        socket = Socket.new(:UNIX, :STREAM)
        connect(socket)
        send_line(socket, line)
        read_line(socket)
      rescue Errno::ENOENT, Errno::ECONNREFUSED
        raise Error, "remote control is off: `config.remote_control true` in the configuration turns it on"
      rescue SystemCallError => e
        raise Error, "cannot reach the terminal: #{e.class.new.message}"
      rescue ArgumentError => e # The path is too long.
        raise Error, "cannot reach the terminal: #{e.message}"
      ensure
        socket&.close
      end

      # Linux says "again" when too many clients wait already, but not when it is
      # our turn.
      def connect(socket)
        attempts ||= (@patience / RETRY).ceil
        socket.connect_nonblock(Socket.sockaddr_un(@path))
      rescue Errno::EAGAIN
        give_up if (attempts -= 1).negative?
        sleep RETRY
        retry
      end

      # A terminal that refuses a request does not read all of it, but answers.
      # While it closes the connection, macOS can say that there is none.
      def send_line(socket, line)
        until line.empty?
          written = socket.write_nonblock(line, exception: false)
          if written == :wait_writable
            socket.wait_writable(@patience) or give_up
          else
            line = line.byteslice(written..)
          end
        end
      rescue Errno::EPIPE, Errno::ECONNRESET, Errno::ENOTCONN
        nil
      end

      def read_line(socket)
        answer = "".b
        until answer.end_with?("\n")
          socket.wait_readable(@patience) or give_up
          chunk = socket.read_nonblock(READ_SIZE, exception: false)
          next if chunk == :wait_readable

          answer << (chunk || raise(Error, "the terminal has ended the connection"))
        end
        answer
      rescue Errno::ECONNRESET
        raise Error, "the terminal has ended the connection"
      end

      def give_up = raise(Error, "the terminal does not answer")
    end
  end
end
