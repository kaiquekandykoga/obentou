# frozen_string_literal: true

require "tmpdir"

module Obentou
  # Programs drive a running terminal through a Unix socket: one JSON object per
  # line for a request, and one for its answer. Whoever can write to the socket
  # can type into the shell.
  module RemoteControl
    # Tells the programs in the terminal where the socket is, or would be.
    VARIABLE = "OBENTOU_SOCKET"

    # Most terminals have no remote control: they load none of this.
    autoload :Client, "#{__dir__}/remote_control/client"
    autoload :Commands, "#{__dir__}/remote_control/commands"
    autoload :Connection, "#{__dir__}/remote_control/connection"
    autoload :Protocol, "#{__dir__}/remote_control/protocol"
    autoload :Request, "#{__dir__}/remote_control/request"
    autoload :Server, "#{__dir__}/remote_control/server"
    autoload :SocketFile, "#{__dir__}/remote_control/socket_file"

    class << self
      # Where the terminal with this process number listens.
      def path(pid = Process.pid, environment: ENV) = File.join(directory(environment), "#{pid}.sock")

      private

      def directory(environment)
        runtime = environment["XDG_RUNTIME_DIR"].to_s
        return File.join(runtime, "obentou") if File.absolute_path?(runtime)

        File.join(Dir.tmpdir, "obentou-#{Process.uid}")
      end
    end
  end
end
