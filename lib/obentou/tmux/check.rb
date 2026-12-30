# frozen_string_literal: true

module Obentou
  module Tmux
    # Compares the settings of a server with those that the terminal needs. It only
    # asks: nothing is changed.
    class Check
      # The first version with allow-passthrough.
      MINIMUM = "3.3"

      def initialize(server, pane)
        @server = server
        @target = pane ? ["-t", pane] : []
      end

      # Yields "ok", "check" or "optional", and what was found.
      def run(&report)
        return report.call("optional", "not found") unless @server

        running = ask("display-message", "-p", "\#{version}")
        version = running || ask("-V")&.delete_prefix("tmux ")
        return report.call("check", "does not answer") unless version

        check_version(version, &report)
        return report.call("optional", "no server runs: its settings are not checked") unless running

        check_keys(&report)
        check_option("allow-passthrough", passthrough, &report)
        check_environment(&report)
        check_features(&report)
      end

      private

      def ask(*) = @server.run(*)&.strip.then { |answer| answer unless answer.to_s.empty? }

      # Others, such as "openbsd-7.8", are taken for new.
      def number(version) = version[/(?:\A|next-)(\d+\.\d+)/, 1]&.then { |digits| Gem::Version.new(digits) }

      def check_version(version)
        @number = number(version)
        return yield("ok", version) if knows?(MINIMUM)

        yield("check", "#{version} is old: images and commands in panes need #{MINIMUM}")
      end

      def knows?(version) = @number.nil? || @number >= Gem::Version.new(version)

      def passthrough
        scope = @target.empty? ? ["-gwv"] : ["-pAv", *@target]
        ask("show-options", *scope, "allow-passthrough")
      end

      def check_keys(&)
        name = "extended-keys"
        value = ask("show-options", "-sv", name)
        needed = Configuration::KEYS_VERSION
        return check_option(name, value, &) if knows?(needed)
        return yield("optional", "#{name} needs tmux #{needed}: Shift+Enter is like Enter") unless enabled?(value)

        yield("check", "#{name} #{value} loses Shift+Enter in most programs before tmux #{needed}: turn it off")
      end

      def enabled?(value) = %w[on always all].include?(value)

      def check_option(name, value, &)
        state(enabled?(value), "#{name} #{value || "is unknown"}", name, &)
      end

      # The names can be patterns.
      def check_environment(&)
        name = RemoteControl::VARIABLE
        patterns = ask("show-options", "-gv", "update-environment").to_s.split
        good = patterns.any? { |pattern| File.fnmatch(pattern, name) }
        state(good, "update-environment #{good ? "has" : "lacks"} #{name}", "update-environment", &)
      end

      def check_features(&)
        clients = ask("list-clients", *@target, "-F", "\#{client_termname} \#{client_termfeatures}")
        clients = clients.to_s.lines.map(&:split).select { |term,| term == Configuration::TERM }
        return if clients.empty?

        wanted = Configuration::FEATURES.select { |_, version| knows?(version) }.keys
        missing = clients.flat_map { |_, features| wanted - features.to_s.split(",") }.uniq
        text = missing.empty? ? "terminal-features complete" : "terminal-features lack #{missing.join(", ")}"
        state(missing.empty?, text, "terminal-features", &)
      end

      def state(good, text, name)
        return yield("ok", text) if good

        yield("check", "#{text}; ~/.tmux.conf needs: #{Configuration::SETTINGS.fetch(name)}")
      end
    end
  end
end
