# frozen_string_literal: true

require "fiddle"

module Obentou
  module Tmux
    # What the system tells about the programs that run.
    module Processes
      # The most that proc_pidpath of macOS accepts.
      PATH_SIZE = 4 * 1024

      class << self
        # The number and the command line of each process on a terminal.
        def on(tty)
          name = tty.delete_prefix("/dev/")
          return [] unless name.match?(%r{\A\w[\w/.]*\z})

          list("-t", name, "-o", "pid=", "-o", "args=").map { |pid, command_line| [pid.to_i, command_line.to_s] }
        end

        # The number of the parent of every process.
        def parents = list("-A", "-o", "pid=", "-o", "ppid=").to_h { |pid, parent| [pid.to_i, parent.to_i] }

        # The path of the program, or nil when the system does not tell.
        def executable(pid)
          path = Platform.macos? ? ask_macos(pid) : File.readlink("/proc/#{pid}/exe")
          path if path && File.file?(path) && File.executable?(path)
        rescue SystemCallError
          nil # It has ended, or this system has no such file.
        end

        private

        def list(*options)
          Subprocess.output(["ps", "-ww", *options]).to_s.each_line.map { |line| line.strip.split(" ", 2) }
        end

        def ask_macos(pid)
          path = "\0".b * PATH_SIZE
          size = path_function&.call(pid, path, PATH_SIZE).to_i
          path.byteslice(0, size).force_encoding(Encoding::UTF_8) if size.positive?
        end

        def path_function
          int = Fiddle::TYPE_INT
          @path_function ||= Fiddle::Function.new(Fiddle.dlopen(nil)["proc_pidpath"],
                                                  [int, Fiddle::TYPE_VOIDP, int], int)
        rescue Fiddle::DLError
          nil
        end
      end
    end
  end
end
