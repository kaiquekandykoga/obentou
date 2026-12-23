# frozen_string_literal: true

require "json"

module Obentou
  module RemoteControl
    # What a client asks for. It waits for one answer.
    class Request
      attr_reader :command, :arguments

      # The block takes the line of the answer.
      def initialize(command, arguments, &reply)
        @command = command
        @arguments = arguments
        @reply = reply
      end

      def answer(result) = finish(ok: true, result:)
      def refuse(message) = finish(ok: false, error: message.to_s)

      private

      def finish(**message)
        reply = @reply or return
        line = Protocol.write(message)
        @reply = nil
        reply.call(line)
      rescue JSON::JSONError, EncodingError => e
        refuse("the result cannot be sent: #{e.message}")
      end
    end
  end
end
