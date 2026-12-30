# frozen_string_literal: true

require "fiddle"

module Obentou
  class Session
    # Asks the system for the current directory of a process: most shells do not tell
    # it. No way starts a program or reads the directory, which can be on a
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
      # The sysctl kern.proc.cwd of FreeBSD fills in a struct kinfo_file. Its members
      # have a fixed width too. The kernel cuts the record off behind the path, and
      # writes the size that is left at its start.
      FREEBSD_NAME = [1, 14, 42].freeze # CTL_KERN, KERN_PROC, KERN_PROC_CWD
      FREEBSD_PATH_OFFSET = 368
      FREEBSD_INFO_SIZE = FREEBSD_PATH_OFFSET + PATH_SIZE
      # What Linux appends to the name of a directory that is gone.
      DELETED = " (deleted)"

      class << self
        # Returns nil when the system does not tell. +ask+ is proc_pidinfo of macOS or
        # sysctl of FreeBSD.
        def of(pid, platform: current_system, ask: function(platform))
          path = case platform
                 when :linux then File.readlink("/proc/#{pid}/cwd")
                 when :macos then ask && ask_macos(pid, ask)
                 when :freebsd then ask && ask_freebsd(pid, ask)
                 end
          path = path.to_s.dup.force_encoding(Encoding::UTF_8)
          path if path.start_with?("/") && !path.b.end_with?(DELETED)
        rescue SystemCallError
          nil # It has ended, or belongs to another user.
        end

        private

        def current_system = Platform.freebsd? ? :freebsd : Platform.current

        def function(platform)
          case platform
          when :macos then pid_info
          when :freebsd then sysctl
          end
        end

        def ask_macos(pid, ask)
          info = "\0".b * INFO_SIZE
          size = ask.call(pid, PATH_INFO, 0, info, INFO_SIZE)
          # Another size means that the layout is not the one that is known here.
          info.byteslice(PATH_OFFSET, PATH_SIZE).unpack1("Z*") if size == INFO_SIZE
        end

        def ask_freebsd(pid, ask)
          name = [*FREEBSD_NAME, pid].pack("i*")
          info = "\0".b * FREEBSD_INFO_SIZE
          length = [FREEBSD_INFO_SIZE].pack("J") # A size_t.
          return unless ask.call(name, FREEBSD_NAME.size + 1, info, length, nil, 0).zero?

          size = length.unpack1("J")
          return unless size.between?(FREEBSD_PATH_OFFSET + 1, FREEBSD_INFO_SIZE)
          # A size that does not fit means another layout.
          return unless info.unpack1("i").between?(FREEBSD_PATH_OFFSET + 1, size)

          info.byteslice(FREEBSD_PATH_OFFSET, size - FREEBSD_PATH_OFFSET).unpack1("Z*")
        end

        def pid_info
          int = Fiddle::TYPE_INT
          @pid_info ||= Fiddle::Function.new(Fiddle.dlopen(nil)["proc_pidinfo"],
                                             [int, int, Fiddle::TYPE_LONG_LONG, Fiddle::TYPE_VOIDP, int], int)
        rescue Fiddle::DLError
          nil
        end

        def sysctl
          pointer = Fiddle::TYPE_VOIDP
          size = Fiddle::TYPE_SIZE_T
          @sysctl ||= Fiddle::Function.new(Fiddle.dlopen(nil)["sysctl"],
                                           [pointer, -Fiddle::TYPE_INT, pointer, pointer, pointer, size],
                                           Fiddle::TYPE_INT)
        rescue Fiddle::DLError
          nil
        end
      end
    end
  end
end
