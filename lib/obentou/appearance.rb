# frozen_string_literal: true

module Obentou
  # Tells whether the system is light or dark, and when that changes.
  #
  # A source has four methods: +look+ starts to find out and must not wait,
  # +scheme+ is what it knows (:light, :dark or nil), +interval+ the seconds
  # between two looks, and +close+ ends it.
  class Appearance
    # :light, :dark, or nil as long as it is unknown.
    attr_reader :scheme

    def self.system_source = Platform.macos? ? Macos.new : Portal.new

    # The block gets the new scheme, on the thread that calls poll. A scheme
    # that is known at once is no change.
    def initialize(source: self.class.system_source, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) },
                   &on_change)
      @source = source
      @clock = clock
      @on_change = on_change
      look
      @scheme = source.scheme
    end

    # For every step of the main loop: nearly always, this only looks at the clock.
    def poll
      return if @closed

      look if @clock.call >= @next_look
      scheme = @source.scheme
      return if scheme.nil? || scheme == @scheme

      @scheme = scheme
      @on_change&.call(scheme)
    end

    # The next poll looks at the system, however long ago the last look was.
    def refresh = @next_look = 0

    def close
      @closed = true
      @source.close
    end

    private

    def look
      @next_look = @clock.call + @source.interval
      @source.look
    end

    # The setting of macOS exists only while the system is dark, also when it
    # changes with the time of the day.
    class Macos
      attr_reader :scheme

      def initialize(dark = -> { Native::CoreFoundation.load.preference?("AppleInterfaceStyle", "Dark") })
        @dark = dark
      end

      def interval = 2

      def look
        @scheme = @dark.call ? :dark : :light
      rescue StandardError
        @scheme = nil
      end

      def close = nil
    end

    # The desktop portal of freedesktop.org, which GNOME, KDE and others have.
    class Portal
      COMMAND = %w[gdbus call --session --timeout 2 --dest org.freedesktop.portal.Desktop
                   --object-path /org/freedesktop/portal/desktop --method org.freedesktop.portal.Settings.Read
                   org.freedesktop.appearance color-scheme].freeze
      # In seconds.
      LIMIT = 3
      # In bytes. The answer is one number.
      LONGEST_ANSWER = 1024

      attr_reader :scheme

      # Desktops say 0, no preference, when the user turns the dark style off.
      def self.parse(answer)
        number = answer.b[/uint32 (\d+)/, 1] or return
        number == "1" ? :dark : :light
      end

      def initialize(command: COMMAND, limit: LIMIT)
        @command = command
        @limit = limit
      end

      def interval = 30
      def busy? = @thread&.alive? || false

      # The answer can take a while, so another thread waits for it.
      def look
        return if busy?

        @thread = Thread.new { @scheme = self.class.parse(ask) }
        @thread.report_on_exception = false
      end

      def close = @thread&.kill

      private

      # Returns what the program prints, or "" without the program.
      def ask
        reader, writer = IO.pipe
        pid = Process.spawn(*@command, in: File::NULL, out: writer, err: File::NULL)
        writer.close
        read(reader)
      rescue SystemCallError, IOError
        ""
      ensure
        [reader, writer].compact.each(&:close)
        stop(pid) if pid
      end

      def read(reader)
        answer = "".b
        deadline = now + @limit
        while answer.bytesize < LONGEST_ANSWER && reader.wait_readable([deadline - now, 0].max)
          chunk = reader.read_nonblock(LONGEST_ANSWER, exception: false) or break
          answer << chunk if chunk.is_a?(String)
        end
        answer
      end

      # It has answered, or takes too long. Until wait, its number belongs to nobody else.
      def stop(pid)
        Process.kill(:KILL, pid)
        Process.wait(pid)
      rescue SystemCallError
        nil
      end

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
