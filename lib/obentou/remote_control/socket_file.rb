# frozen_string_literal: true

require "socket"

module Obentou
  module RemoteControl
    # The socket in the file system, in a directory that only the user can enter.
    class SocketFile
      # Numbers of processes are smaller, and 0 is not one.
      NAME = /\A([1-9]\d{0,8})\.sock\z/

      # Accepts the connections.
      attr_reader :server

      def initialize(path)
        @path = path
        prepare_directory
        remove_leftovers
        File.unlink(path) if socket?(path)
        listen
      rescue SystemCallError, ArgumentError => e # Ruby has the second one for a path that is too long.
        # The message of an error of the system has the function of Ruby that failed.
        raise Error, "cannot listen at #{path}: #{e.is_a?(SystemCallError) ? e.class.new.message : e.message}"
      end

      # Another terminal can have replaced the file. Its number is not used
      # again before the socket is closed, so this comes first.
      def close
        File.unlink(@path) if !@server.closed? && identity == @identity
      rescue SystemCallError
        nil # The directory can be gone too.
      ensure
        @server.close
      end

      private

      # Others can write to the directory for temporary files, and create ours
      # before we do.
      def prepare_directory
        directory = File.dirname(@path)
        begin
          Dir.mkdir(directory, 0o700)
        rescue Errno::EEXIST
          nil
        end
        stat = File.lstat(directory)
        raise Error, "#{directory} is not a directory" unless stat.directory?
        raise Error, "#{directory} belongs to another user" unless stat.owned?

        File.chmod(0o700, directory)
      end

      # Terminals that have crashed leave their sockets.
      def remove_leftovers
        directory = File.dirname(@path)
        Dir.each_child(directory) do |name|
          pid = name[NAME, 1] or next
          path = File.join(directory, name)
          File.unlink(path) if socket?(path) && ended?(pid.to_i)
        rescue Errno::ENOENT
          next # Another terminal was quicker.
        end
      end

      def ended?(pid)
        Process.kill(0, pid)
        false
      rescue Errno::ESRCH
        true
      rescue SystemCallError
        false # It belongs to somebody else.
      end

      def socket?(path)
        File.lstat(path).socket?
      rescue Errno::ENOENT
        false
      end

      # Until the mode is set, the directory protects the socket. The umask would
      # do it at once, but it belongs to all threads.
      def listen
        @server = UNIXServer.new(@path)
        @identity = identity
        File.chmod(0o600, @path)
      rescue SystemCallError
        close if @server
        raise
      end

      def identity
        stat = File.lstat(@path)
        [stat.dev, stat.ino]
      end
    end
  end
end
