# frozen_string_literal: true

module Obentou
  module Tmux
    # Finds the socket of the window that shows a pane. A pane lives longer than
    # the window that it was opened in, whose socket its programs were told.
    class WindowSocket
      # Returns nil when it is not known.
      def self.path(environment, tmux: Tmux)
        server = tmux.server(environment)
        pane = tmux.pane(environment)
        new(server, pane, environment).path if server && pane
      end

      def initialize(server, pane, environment, parents: Processes.method(:parents))
        @server = server
        @pane = pane
        @environment = environment
        @parents = parents
      end

      # What runs now is certain. The session can have been told by a client that
      # has gone, but knows more when the window is no parent of the client.
      def path = of_clients || of_session

      private

      # The client that was used last comes first.
      def of_clients
        clients = @server.run("list-clients", "-t", @pane, "-F", "\#{client_activity} \#{client_pid}")
        clients = clients.to_s.lines.map { |line| line.split.map(&:to_i) }
        return if clients.empty?

        parents = @parents.call
        clients.sort_by { |activity, _| -activity }.lazy.filter_map { |_, pid| of_ancestor(pid, parents) }.first
      end

      def of_ancestor(pid, parents)
        # Processes can end and begin while the system lists them.
        seen = Set.new
        while pid && pid > 1 && seen.add?(pid)
          path = directories.map { |directory| File.join(directory, "#{pid}.sock") }.find { |file| ours?(file) }
          return path if path

          pid = parents[pid]
        end
      end

      # The directory for temporary files can be another one in the pane.
      def directories
        @directories ||= [RemoteControl.path(environment: @environment), @environment[RemoteControl::VARIABLE].to_s]
                         .select { |path| File.absolute_path?(path) }.map { |path| File.dirname(path) }.uniq
      end

      def of_session
        name = RemoteControl::VARIABLE
        path = @server.run("show-environment", "-t", @pane, name).to_s.chomp.delete_prefix("#{name}=")
        path if File.basename(path).match?(RemoteControl::SocketFile::NAME) && ours?(path)
      end

      def ours?(path)
        stat = File.lstat(path)
        stat.socket? && stat.owned?
      rescue SystemCallError, ArgumentError
        false
      end
    end
  end
end
