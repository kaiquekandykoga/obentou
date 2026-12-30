# frozen_string_literal: true

require "etc"
require "fiddle"
require "io/console"
require "pty"
require_relative "session/working_directory"

module Obentou
  # A program that runs on a pseudo terminal. Two threads move the bytes, so
  # the window never waits for the program.
  class Session
    READ_SIZE = 16 * 1024
    # When this many reads wait to be handled, the program has to wait too.
    BACKLOG = 64
    # Bytes that can wait for a program that does not read its input. Output
    # can ask for answers without an end.
    INPUT_LIMIT = 64 * 1024 * 1024
    # A program in the background can keep the terminal after ours has ended,
    # and go on writing. The system holds back less output than this many reads
    # give, and passes the last of it on within these seconds.
    LAST_READS = 64
    LAST_OUTPUT = 0.05
    # Programs would take us for another terminal or multiplexer, or prefer the
    # size of another terminal to ours.
    FOREIGN_VARIABLES = %w[
      COLUMNS LINES TERMCAP WINDOWID TMUX TMUX_PANE STY WINDOW VTE_VERSION TERM_FEATURES COLORFGBG
      KITTY_WINDOW_ID KITTY_PID KITTY_PUBLIC_KEY KITTY_LISTEN_ON KITTY_INSTALLATION_DIR KITTY_SHELL_INTEGRATION
      GHOSTTY_RESOURCES_DIR GHOSTTY_BIN_DIR GHOSTTY_SHELL_FEATURES GHOSTTY_SHELL_INTEGRATION_XDG_DIR
      ITERM_SESSION_ID ITERM_PROFILE LC_TERMINAL LC_TERMINAL_VERSION TERM_SESSION_ID
      WEZTERM_PANE WEZTERM_UNIX_SOCKET WEZTERM_EXECUTABLE WEZTERM_EXECUTABLE_DIR WEZTERM_CONFIG_FILE WEZTERM_CONFIG_DIR
      ALACRITTY_WINDOW_ID ALACRITTY_SOCKET ALACRITTY_LOG ZELLIJ ZELLIJ_SESSION_NAME ZELLIJ_PANE_ID
      KONSOLE_VERSION KONSOLE_DBUS_SERVICE KONSOLE_DBUS_SESSION KONSOLE_DBUS_WINDOW KONSOLE_PROFILE_NAME
      GNOME_TERMINAL_SCREEN GNOME_TERMINAL_SERVICE TILIX_ID TERMINATOR_UUID XTERM_VERSION WT_SESSION WT_PROFILE_ID
      INSIDE_EMACS NVIM VIM_TERMINAL TERMINAL_EMULATOR ZED_TERM VSCODE_INJECTION TABBY_CONFIG_DIRECTORY
      WARP_HONOR_PS1 WARP_IS_LOCAL_SHELL_SESSION
    ].freeze
    # The flags for the input are the first member of every struct termios.
    TERMIOS_SIZE = 256
    UTF8_INPUT = 0x4000
    APPLY_NOW = 0

    class << self
      # Shells know by the dash in front of their name that this is a login.
      def login_shell
        shell = [ENV.fetch("SHELL", nil), Etc.getpwuid&.shell].find { |path| path && program?(path) } || "/bin/sh"
        [[shell, "-#{File.basename(shell)}"]]
      end

      # The functions that read and change the settings of a terminal, or nil.
      def terminal_functions
        @terminal_functions ||= begin
          library = Fiddle.dlopen(nil)
          int = Fiddle::TYPE_INT
          [Fiddle::Function.new(library["tcgetattr"], [int, Fiddle::TYPE_VOIDP], int),
           Fiddle::Function.new(library["tcsetattr"], [int, int, Fiddle::TYPE_VOIDP], int)]
        end
      rescue Fiddle::DLError
        nil # Lines can still be edited, byte by byte.
      end

      # The function that tells which process group is in the foreground, or nil.
      def foreground_function
        @foreground_function ||=
          Fiddle::Function.new(Fiddle.dlopen(nil)["tcgetpgrp"], [Fiddle::TYPE_INT], Fiddle::TYPE_INT)
      rescue Fiddle::DLError
        nil
      end

      private

      # The system looks for a name without a directory.
      def program?(path) = path.include?("/") ? File.file?(path) && File.executable?(path) : !path.empty?
    end

    # The block is called, from another thread, when there is something new.
    def initialize(cols:, rows:, command: nil, env: {}, directory: nil, pixels: [0, 0], &notify)
      @notify = notify
      @output = Thread::SizedQueue.new(BACKLOG)
      @waiting = "".b
      @more_input = Thread::ConditionVariable.new
      @lock = Thread::Mutex.new
      @writing = false
      @notified = false
      @closed = false
      spawn(command || self.class.login_shell, environment.merge(env), directory) { resize(cols, rows, pixels:) }
      @last_reads = LAST_READS
      @end, @end_signal = IO.pipe
      @threads = [Thread.new { read_output }, Thread.new { write_input }, Thread.new { wait_for_end }]
    end

    # Returns the next output, or nil when there is none.
    def take
      @notified = false
      @output.pop(timeout: 0)
    end

    def output? = !@output.empty?

    # True when the program has ended. There can still be output to take.
    def closed? = @closed

    # Whether the program, such as a shell, has started another one that uses
    # the terminal now. False when the system does not tell.
    def busy? = !foreground.nil?

    # The number of that other one, or nil. When there are several, it is the first.
    def foreground
      return if @closed || @reading.closed?

      group = self.class.foreground_function&.call(@reading.fileno)
      group if group&.positive? && group != @pid
    rescue IOError
      nil # The program has just ended.
    end

    # The current directory of the program, or nil when it has ended or the system
    # does not tell.
    def directory = (WorkingDirectory.of(@pid) if !@closed && @waiter.alive?)

    # The device of the terminal that the program sees, such as "/dev/ttys003".
    # Ruby names its end after the other one.
    def tty = @tty ||= @reading.path

    # Returns nil when the program still runs, and 128 more than the signal when
    # one ended it, as shells do. The end of its output is noticed a little
    # before its own end.
    def exit_status
      status = @waiter.join(@closed ? 1 : 0)&.value or return
      status.exitstatus || (128 + status.termsig)
    end

    # Writes now if possible; the rest is written in the background, and what
    # is too much is lost.
    def write(bytes)
      return if @closed

      bytes = bytes.b
      @lock.synchronize do
        bytes = write_directly(bytes) unless @writing
        return if bytes.empty? || (@waiting.bytesize + bytes.bytesize > INPUT_LIMIT && !@waiting.empty?)

        @writing = true
        @waiting << bytes
        @more_input.signal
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
      Process.kill(:HUP, @pid) if @waiter.alive?
    rescue SystemCallError
      nil # It ended in the meantime.
    ensure
      @threads.each(&:kill)
      [@reading, @writing_end, @end, @end_signal].each { |io| io.close unless io.closed? }
    end

    private

    def environment
      defaults = { "TERM" => "xterm-256color", "COLORTERM" => "truecolor", "TERM_PROGRAM" => "obentou",
                   "TERM_PROGRAM_VERSION" => VERSION, **FOREIGN_VARIABLES.to_h { |name| [name, nil] } }
      # An empty variable is like one that is not set.
      defaults["LANG"] = "en_US.UTF-8" if %w[LANG LC_ALL LC_CTYPE].all? { |name| ENV.fetch(name, "").empty? }
      defaults
    end

    def spawn(command, env, directory)
      options = directory ? { chdir: directory } : {}
      self.class.terminal_functions # Looking for them takes time, and then every moment counts.
      start = lambda do
        @reading, @writing_end, @pid = PTY.spawn(env, *words(command), **options)
        yield # The size: a quick program asks for it at once.
        expect_utf8
      end
      # Bundler's settings are for this program, not for the ones it runs.
      defined?(Bundler) ? Bundler.with_unbundled_env(&start) : start.call
      @waiter = Process.detach(@pid)
    rescue SystemCallError, ArgumentError, TypeError => e
      raise Error, "cannot run #{Array(command.first).first}: #{e.message}"
    end

    # Ruby gives one word to a shell, which would split a path with spaces.
    def words(command)
      program = command.first
      command.one? && program.is_a?(String) && File.file?(program) ? [[program, program]] : command
    end

    # The system edits lines for simple programs: backspace has to delete a
    # whole character. This comes long before the program changes the terminal
    # itself, and systems that do not know the flag ignore it.
    def expect_utf8
      get, set = self.class.terminal_functions
      # macOS drops what a program has written when the settings change.
      return if get.nil? || @reading.wait_readable(0)

      settings = "\0".b * TERMIOS_SIZE
      return unless get.call(@reading.fileno, settings).zero?

      settings[0, 4] = [settings.unpack1("I") | UTF8_INPUT].pack("I")
      set.call(@reading.fileno, APPLY_NOW, settings)
    end

    def read_output
      while output_comes?
        @output << read_available
        notify_once
      end
      finish
    rescue SystemCallError, IOError
      finish # Linux reports the end as an I/O error.
    end

    def finish
      @closed = true
      @notify&.call
    end

    # Closing one end of a pipe wakes up the thread that waits for output.
    def wait_for_end
      @waiter.join
      @end_signal.close
    end

    # Waits for the next output. The end of the terminal counts too.
    def output_comes?
      ready, = IO.select([@reading, @end])
      return true unless ready.include?(@end)

      @last_reads -= 1
      @last_reads >= 0 && !@reading.wait_readable(LAST_OUTPUT).nil?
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
        @writing_end.write(next_input)
      end
    rescue SystemCallError, IOError
      nil # The program is gone.
    end

    # Called when everything before it is written.
    def next_input
      @lock.synchronize do
        @writing = false if @waiting.empty?
        @more_input.wait(@lock) while @waiting.empty?
        @waiting.tap { @waiting = "".b }
      end
    end
  end
end
