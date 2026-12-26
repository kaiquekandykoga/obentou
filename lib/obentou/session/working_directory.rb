# frozen_string_literal: true

require "fiddle"

module Obentou
  class Session
    # Asks the system for the current directory of a process: most shells do not tell
    # it. Neither way starts a program or reads the directory, which can be on a
    # network that does not answer.
    module WorkingDirectory
      # proc_pidinfo of macOS fills in a struct proc_vnodepathinfo, which has a struct
      # vnode_info and a path of MAXPATHLEN bytes for the current directory, and the
      # same for the root. All members have a fixed width (uint32_t, int64_t...), so
      # that these numbers are the same for every processor.
      PATH_INFO = 9
      PATH_OFFSET = 152
      PATH_SIZE = 1024
      INFO_SIZE = 2 * (PATH_OFFSET + PATH_SIZE)
      # What Linux appends to the name of a directory that is gone.
      DELETED = " (deleted)"

      class << self
        # Returns nil when the system does not tell. +ask+ is proc_pidinfo.
        def of(pid, platform: Platform.current, ask: (pid_info if platform == :macos))
          path = case platform
                 when :linux then File.readlink("/proc/#{pid}/cwd")
                 when :macos then ask && ask_macos(pid, ask)
                 end
          path = path.to_s.dup.force_encoding(Encoding::UTF_8)
          path if path.start_with?("/") && !path.b.end_with?(DELETED)
        rescue SystemCallError
          nil # It has ended, or belongs to another user.
        end

        private

        def ask_macos(pid, ask)
          info = "\0".b * INFO_SIZE
          size = ask.call(pid, PATH_INFO, 0, info, INFO_SIZE)
          # Another size means that the layout is not the one that is known here.
          info.byteslice(PATH_OFFSET, PATH_SIZE).unpack1("Z*") if size == INFO_SIZE
        end

        def pid_info
          int = Fiddle::TYPE_INT
          @pid_info ||= Fiddle::Function.new(Fiddle.dlopen(nil)["proc_pidinfo"],
                                             [int, int, Fiddle::TYPE_LONG_LONG, Fiddle::TYPE_VOIDP, int], int)
        rescue Fiddle::DLError
          nil
        end
      end
    end
  end
end
