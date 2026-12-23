# frozen_string_literal: true

require "json"

module Obentou
  module RemoteControl
    # The lines that a client and the terminal exchange.
    module Protocol
      # Bytes of a request.
      REQUEST_LIMIT = 1024 * 1024
      # A request needs two levels.
      DEPTH_LIMIT = 8
      MEMBERS = %w[command arguments].freeze

      class << self
        # Returns the name of the command and its arguments.
        def read_request(line)
          request = parse(line)
          raise Error, "a request has to be a JSON object" unless request.is_a?(Hash)

          unknown = request.keys - MEMBERS
          raise Error, "a request does not know #{unknown.first.inspect}" if unknown.any?

          command = request["command"]
          arguments = request.fetch("arguments", {})
          raise Error, "a request needs a \"command\", which is text" unless command.is_a?(String)
          raise Error, "\"arguments\" has to be a JSON object" unless arguments.is_a?(Hash)

          [command, arguments]
        end

        def write(message) = "#{JSON.generate(clean(message))}\n"

        private

        def parse(line)
          line = line.dup.force_encoding(Encoding::UTF_8)
          raise Error, "the request is not valid UTF-8" unless line.valid_encoding?

          JSON.parse(line, max_nesting: DEPTH_LIMIT)
        rescue JSON::NestingError
          raise Error, "the request is nested too deeply"
        rescue JSON::ParserError
          raise Error, "the request is not valid JSON"
        end

        # Programs can write any bytes to the screen, but JSON is UTF-8.
        def clean(value)
          case value
          when String then to_utf8(value)
          when Array then value.map { |member| clean(member) }
          when Hash then value.transform_values { |member| clean(member) }
          else value
          end
        end

        def to_utf8(text)
          text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
          text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).scrub
        end
      end
    end
  end
end
