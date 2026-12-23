# frozen_string_literal: true

module Obentou
  # Shows notifications of the desktop. The text can come from any program: it
  # is never code, and there is no shell.
  class Notifier
    # In seconds. Each notification starts a process.
    PAUSE = 1.0
    # Characters.
    TITLE_LIMIT = 256
    BODY_LIMIT = 1024
    SCRIPT = ["on run argv", "display notification (item 2 of argv) with title (item 1 of argv)", "end run"].freeze
    MARKUP = { "&" => "&amp;", "<" => "&lt;", ">" => "&gt;" }.freeze
    # Returns the thread that waits for the program.
    SPAWN = lambda do |program, *arguments|
      start = lambda do
        Process.spawn([program, program], *arguments, in: File::NULL, out: File::NULL, err: File::NULL, pgroup: true)
      end
      # Bundler's settings are for this program, not for the ones it runs.
      Process.detach(defined?(Bundler) ? Bundler.with_unbundled_env(&start) : start.call)
    end

    def initialize(platform: Platform.current, spawner: SPAWN,
                   clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
      @platform = platform
      @spawner = spawner
      @clock = clock
      @next_time = nil
    end

    # Returns whether it was sent. The ones that come too fast are lost.
    def notify(title, body)
      time = @clock.call
      return false if @next_time && time < @next_time

      @next_time = time + PAUSE
      title = clean(title, TITLE_LIMIT)
      @spawner.call(*command(title.empty? ? "obentou" : title, clean(body, BODY_LIMIT)))
      true
    rescue SystemCallError, ArgumentError
      false # The program is missing, for example.
    end

    private

    def command(title, body)
      return ["osascript", *SCRIPT.flat_map { |line| ["-e", line] }, "--", title, body] if @platform == :macos

      ["notify-send", "--app-name=obentou", "--", title, *(escape(body) unless body.empty?)]
    end

    # Only the body can have markup, and notify-send replaces "\n" in it.
    def escape(body) = body.gsub(/[&<>]/, MARKUP).gsub("\\") { "\\\\" }

    # An argument of a program cannot have a NUL byte.
    def clean(text, limit)
      text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
      text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).scrub
          .delete("\0").gsub(/[[:cntrl:]]+/, " ")[0, limit]
    end
  end
end
