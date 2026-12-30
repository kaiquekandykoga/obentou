# frozen_string_literal: true

module Obentou
  module RemoteControl
    # What a client can ask for. Only what is in these tables can be reached:
    # nothing here runs Ruby, or reads the clipboard.
    module Commands
      SOURCES = {
        "screen" => lambda(&:text),
        # From the shell, the command that still runs is the one that asks.
        "last-output" => lambda do |api|
          command = api.commands.reverse_each.find { |known| !known.running? }
          raise Error, "the last command ran in tmux, which keeps its output" if command&.pane

          command&.output or
            raise Error, "there is no output of a command: the shell needs the integration (see " \
                         "obentou shell-integration --help)"
        end,
        "selection" => ->(api) { api.selection or raise Error, "nothing is selected" }
      }.freeze

      # The keywords of these are the arguments of the client.
      QUESTIONS = {
        "get-text" => ->(api, source: "screen") { SOURCES.fetch(source).call(api) },
        "list-commands" => ->(api) { api.commands.map { |command| describe(command) } }
      }.freeze
      # These have no result.
      ORDERS = {
        "send-text" => ->(api, text:) { api.send_text(text) },
        "set-theme" => ->(api, name:) { api.theme = name },
        "set-font-size" => ->(api, size:) { api.font_size = size },
        "notify" => ->(api, text:, title: nil) { api.notify(text, **{ title: }.compact) },
        "clear" => lambda(&:clear),
        "screenshot" => ->(api, path:) { api.screenshot(path) }
      }.freeze
      NAMES = [*QUESTIONS.keys, *ORDERS.keys].freeze

      # As Ruby calls the parameters that are arguments of the client.
      KEYWORDS = %i[key keyreq].freeze
      TEXT = ["text", ->(value) { value.is_a?(String) && value.valid_encoding? }].freeze
      # What an argument has to be.
      ARGUMENTS = {
        text: TEXT, title: TEXT, name: TEXT,
        source: ["screen, last-output or selection", ->(value) { SOURCES.key?(value) }],
        size: ["a number", ->(value) { value.is_a?(Numeric) && value.finite? }],
        path: ["an absolute path", ->(value) { TEXT.last.call(value) && File.absolute_path?(value) }]
      }.freeze

      class << self
        # Returns the result, or raises an Error with a message for the client.
        def run(api, name, arguments)
          action = QUESTIONS[name] || ORDERS[name] or
            raise Error, "unknown command: #{name.inspect} (known: #{NAMES.join(", ")})"
          result = action.call(api, **check(name, action, arguments))
          result if QUESTIONS.key?(name)
        rescue Error
          raise
        rescue SystemCallError => e
          raise Error, e.message.sub(/ @ \w+ - /, ": ") # Without the function of Ruby that failed.
        rescue StandardError => e
          raise Error, e.message
        end

        private

        def check(name, action, arguments)
          known = action.parameters.filter_map { |kind, argument| [argument, kind] if KEYWORDS.include?(kind) }.to_h
          unknown = arguments.keys - known.keys.map(&:to_s)
          raise Error, "#{name} does not know #{unknown.first.inspect}" if unknown.any?

          known.filter_map { |argument, kind| read(name, argument, kind, arguments) }.to_h
        end

        def read(name, argument, kind, arguments)
          value = arguments.fetch(argument.to_s) do
            return unless kind == :keyreq

            raise Error, "#{name} needs \"#{argument}\""
          end
          expected, valid = ARGUMENTS.fetch(argument)
          raise Error, "\"#{argument}\" has to be #{expected}" unless valid.call(value)

          [argument, value]
        end

        def describe(command)
          { text: command.text, exit_status: command.exit_status, running: command.running?, failed: command.failed?,
            duration: command.duration, started_at: command.started_at&.strftime("%Y-%m-%dT%H:%M:%S%:z"),
            cwd: command.cwd, pane: command.pane }
        end
      end
    end
  end
end
