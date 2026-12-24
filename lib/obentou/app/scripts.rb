# frozen_string_literal: true

module Obentou
  class App
    # Runs what scripts have added: bindings, hooks and timers. Their mistakes
    # are reported and never end the terminal.
    module Scripts
      # Seconds between two looks at the files of the configuration.
      WATCH_INTERVAL = 0.5

      Timer = Struct.new(:time, :interval, :block)

      def after(seconds, &block)
        @timers << Timer.new(now + seconds, nil, block)
      end

      def run_binding(press) = run_action(binding_for(press))

      # Runs an action by its name, or a block. +what+ is for the message about a mistake.
      def run_action(action, what = "binding")
        guard(what) do
          case action
          when :quit then request_quit
          when Symbol then @api.public_send(action)
          else action.call(@api)
          end
        end
        redraw
      end

      # A mistake in a script must not take the terminal down. Returns its
      # message, or nil. The +known+ one is not reported again.
      def guard(what, known: nil)
        yield
        nil
      rescue SystemExit, SignalException
        raise
      rescue Exception => e # rubocop:disable Lint/RescueException
        message = "error in a #{what}: #{describe(e)}"
        Api.report message unless message == known
        message
      end

      private

      def start_timers
        @timers.reject!(&:interval)
        @config.timers.each { |seconds, block| @timers << Timer.new(now + seconds, seconds, block) }
        return unless @watch

        @timers << Timer.new(now + WATCH_INTERVAL, WATCH_INTERVAL, ->(_) { reload_config if @watch.changed? })
      end

      def run_timers
        return if @timers.empty?

        time = now
        due, @timers = @timers.partition { |timer| timer.time <= time }
        config = @config
        due.sort_by.with_index { |timer, index| [timer.time, index] }.each do |timer|
          # The one before it can have loaded another configuration.
          next if timer.interval && !@config.equal?(config)

          @timers << Timer.new(time + timer.interval, timer.interval, timer.block) if timer.interval
          guard("timer") { timer.block.call(@api) }
        end
      end

      def run_hooks(name, *arguments)
        return unless @config.hooks.key?(name)

        @config.hooks[name].each { |hook| guard("#{name} hook") { hook.call(@api, *arguments) } }
      end

      # The message of an exception is code of the script too.
      def describe(error)
        error.full_message(highlight: false)
      rescue StandardError
        "#{error.class} at #{error.backtrace&.first}"
      end
    end
  end
end
