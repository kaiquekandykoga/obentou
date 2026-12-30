# frozen_string_literal: true

module Obentou
  # Asks a tmux that runs in the terminal, or around this program. Everything here
  # waits for other programs, up to a second for each, and returns nil when they fail.
  module Tmux
    autoload :Check, "#{__dir__}/tmux/check"
    autoload :Configuration, "#{__dir__}/tmux/configuration"
    autoload :Processes, "#{__dir__}/tmux/processes"
    autoload :Subprocess, "#{__dir__}/tmux/subprocess"
    autoload :WindowSocket, "#{__dir__}/tmux/window_socket"

    # A program that the desktop has started has a short PATH.
    DIRECTORIES = %w[/opt/homebrew/bin /usr/local/bin /opt/local/bin].freeze
    PROGRAM = /\A-?tmux(?:-?(?:next|\d)[\w.]*)?\z/
    # What some systems show for a client: "tmux: client (/tmp/tmux-501/default)".
    TITLE = ": client ("
    # FreeBSD adds the name of the program: "tmux: client (/tmp/tmux-501/default) (tmux)".
    TITLE_END = /\)(?: \([^()]*\))?\z/
    # The options come first, and the commands after them can be long. A path has fewer
    # words than this.
    OPTIONS_LENGTH = 4096
    WORD_LIMIT = 16
    # The options of tmux itself that have a value.
    WITH_VALUE = /[cfLST]/
    DEFAULT_SOCKET = %w[-L default].freeze
    # The name comes last, as it can have spaces.
    CLIENT_FORMAT = "\#{client_tty} \#{client_pid} \#{pane_id} \#{client_session}"
    CLIENT = /\A(\S+) (\d+) (%\d{1,9}) (.+)\z/
    # More programs than this on one terminal are not looked at.
    CLIENT_LIMIT = 4

    # Without UTF-8, tmux would replace characters in its answers.
    module Commands
      # Returns the output, or nil.
      def run(*arguments) = Subprocess.output([program, "-u", *socket_arguments, *arguments])
    end

    Server = Data.define(:program, :socket_arguments) { include Commands }
    # +session+ is its name, and +pane+ the active one, such as "%3".
    Client = Data.define(:program, :socket_arguments, :tty, :pid, :session, :pane) { include Commands }

    class << self
      # The client that runs on a terminal, such as "/dev/ttys003", or nil.
      def client_on(tty)
        Processes.on(tty.to_s).first(CLIENT_LIMIT).each do |pid, command_line|
          arguments = socket_arguments(command_line) or next
          program = Processes.executable(pid) || find_program or next
          client = client_of(Server.new(program, arguments), tty)
          return client if client
        end
        nil
      end

      # The server whose pane a program with this environment runs in, or nil.
      def server(environment)
        path, pid = environment["TMUX"].to_s.match(/\A(.+),(\d+),\d*\z/)&.captures
        program = path && (Processes.executable(pid.to_i) || find_program(environment)) or return
        Server.new(program, ["-S", path])
      end

      # The pane that a program with this environment runs in, or nil.
      def pane(environment) = environment["TMUX_PANE"].to_s[/\A%\d{1,9}\z/]

      # The server that tmux uses without options. It does not have to run.
      def default_server(environment)
        program = find_program(environment) or return
        Server.new(program, DEFAULT_SOCKET)
      end

      # How to reach the server of a client with this command line, or nil when it
      # is another program.
      def socket_arguments(command_line)
        path = path_in_title(command_line)
        return ["-S", path] if path

        program, *words = command_line[0, OPTIONS_LENGTH].split
        chosen_socket(words) if program && File.basename(program).match?(PROGRAM)
      end

      private

      def path_in_title(command_line)
        name, title, rest = command_line.partition(TITLE)
        return if title.empty? || !name.include?("tmux") || name.match?(/\s/)

        length = rest.index(TITLE_END)
        rest[0, length] if length&.positive?
      end

      def chosen_socket(words)
        chosen = {}
        while words.first&.match?(/\A-[^-]/)
          letters = words.shift
          position = letters.index(WITH_VALUE, 1) or next
          value = letters[(position + 1)..]
          value = words.shift.to_s if value.empty?
          value = whole_path(value, words) if letters[position] == "S"
          chosen["-#{letters[position]}"] = value
        end
        chosen.slice("-S").first || chosen.slice("-L").first || DEFAULT_SOCKET
      end

      # The system does not tell spaces in a word from those between words.
      def whole_path(path, words)
        count = (0..[words.size, WORD_LIMIT].min).find do |number|
          File.socket?([path, *words.first(number)].join(" "))
        end || 0
        [path, *words.shift(count)].join(" ")
      end

      def client_of(server, tty)
        server.run("list-clients", "-F", CLIENT_FORMAT).to_s.each_line(chomp: true) do |line|
          device, pid, pane, session = line.match(CLIENT)&.captures
          return Client.new(*server.deconstruct, tty, pid.to_i, session, pane) if device == tty
        end
        nil
      end

      def find_program(environment = ENV)
        directories = environment["PATH"].to_s.split(File::PATH_SEPARATOR).select { |path| File.absolute_path?(path) }
        [*directories, *DIRECTORIES].map { |path| File.join(path, "tmux") }
                                    .find { |path| File.file?(path) && File.executable?(path) }
      end
    end
  end
end
