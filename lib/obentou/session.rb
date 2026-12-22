# frozen_string_literal: true

require "etc"
require "io/console"
require "pty"

module Obentou
  # A program that runs on a pseudo terminal. Two threads move the bytes, so
  # the window never waits for the program.
  class Session
    READ_SIZE = 16 * 1024
    # When this many reads wait to be handled, the program has to wait too.
    BACKLOG = 64

    class << self
      # Shells know by the dash in front of their name that this is a login.
      def login_shell
        shell = ENV["SHELL"] || Etc.getpwuid&.shell
        shell = "/bin/sh" if shell.nil? || shell.empty?
        [[shell, "-#{File.basename(shell)}"]]
      end
    end

    # The block is called, from another thread, when there is something new.
    def initialize(cols:, rows:, command: nil, env: {}, directory: nil, pixels: [0, 0], &notify)
      @notify = notify
      @output = Thread::SizedQueue.new(BACKLOG)
      @input = Thread::Queue.new
      @lock = Thread::Mutex.new
      @writing = false
      @notified = false
      @closed = false
      spawn(command || self.class.login_shell, environment.merge(env), directory)
      resize(cols, rows, pixels:)
      @reader = Thread.new { read_output }
      @writer = Thread.new { write_input }
    end

    # Returns the next output, or nil when there is none.
    def take
      @notified = false
      @output.pop(timeout: 0)
    end

    def output? = !@output.empty?

    # True when the program has ended. There can still be output to take.
    def closed? = @closed

    # Returns nil when the program still runs, and 128 more than the signal when
    # one ended it, as shells do. The end of its output is noticed a little
    # before its own end.
    def exit_status
      status = @waiter.join(@closed ? 1 : 0)&.value or return
      status.exitstatus || (128 + status.termsig)
    end

    # Writes now if possible; the rest is written in the background.
    def write(bytes)
      return if @closed

      bytes = bytes.b
      @lock.synchronize do
        bytes = write_directly(bytes) unless @writing
        return if bytes.empty?

        @writing = true
        @input << bytes
      end
    rescue SystemCallError, IOError
      nil # The program is gone; the reader will notice.
    end

    def resize(cols, rows, pixels: [0, 0])
      @reading.winsize = [rows, cols, *pixels]
    rescue SystemCallError, IOError
      nil # The program is gone.
    end

    def close
      Process.kill(:HUP, @pid) unless @closed
    rescue SystemCallError
      nil # It ended in the meantime.
    ensure
      [@reader, @writer].each(&:kill)
      [@reading, @writing_end].each { |io| io.close unless io.closed? }
    end

    private

    def environment
      defaults = { "TERM" => "xterm-256color", "COLORTERM" => "truecolor", "TERM_PROGRAM" => "obentou",
                   "TERM_PROGRAM_VERSION" => VERSION,
                   # Programs would prefer the size of another terminal to ours.
                   "COLUMNS" => nil, "LINES" => nil }
      defaults["LANG"] = "en_US.UTF-8" unless %w[LANG LC_ALL LC_CTYPE].any? { |name| ENV.key?(name) }
      defaults
    end

    def spawn(command, env, directory)
      options = directory ? { chdir: directory } : {}
      start = -> { PTY.spawn(env, *command, **options) }
      # Bundler's settings are for this program, not for the ones it runs.
      @reading, @writing_end, @pid = defined?(Bundler) ? Bundler.with_unbundled_env(&start) : start.call
      @waiter = Process.detach(@pid)
    rescue SystemCallError => e
      raise Error, "cannot run #{Array(command.first).first}: #{e.message}"
    end

    def read_output
      loop do
        @output << read_available
        notify_once
      end
    rescue SystemCallError, IOError
      @closed = true # Linux reports the end as an I/O error.
      @notify&.call
    end

    # Some systems give a little at a time: collect what is already there.
    def read_available
      data = @reading.readpartial(READ_SIZE)
      data << read_more(READ_SIZE - data.bytesize) while data.bytesize < READ_SIZE
      data
    rescue SystemCallError, IOError
      raise if data.nil?

      data # The program ended after this; the next read will say so again.
    end

    # Raises an error when there is nothing to read now.
    def read_more(size) = @reading.read_nonblock(size)

    def notify_once
      return if @notified

      @notified = true
      @notify&.call
    end

    # Returns what could not be written.
    def write_directly(bytes)
      written = @writing_end.write_nonblock(bytes, exception: false)
      written.is_a?(Integer) ? bytes.byteslice(written..) : bytes
    end

    def write_input
      loop do
        @writing_end.write(@input.pop)
        @lock.synchronize { @writing = false if @input.empty? }
      end
    rescue SystemCallError, IOError
      nil # The program is gone.
    end
  end
end
