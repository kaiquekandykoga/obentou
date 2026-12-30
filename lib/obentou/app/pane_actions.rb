# frozen_string_literal: true

module Obentou
  class App
    # Does what the keys for the window mean in the active pane of tmux. All of it
    # waits for tmux, and so runs in the background.
    class PaneActions
      # Shells that draw their prompt again for Ctrl+L, as no other program may get
      # it. In sh, which has no editor on some systems, it would be part of a command.
      SHELLS = %w[bash zsh fish ksh mksh].freeze
      REDRAW = "C-l"
      # Seconds that a shell gets to draw its prompt again.
      REDRAW_LIMIT = 0.3
      REDRAW_PAUSE = 0.02
      PLACE = "\#{scroll_position} \#{copy_cursor_y}"

      # The command line of the program in the foreground of a terminal, or nil.
      def self.foreground(tty)
        name = tty.delete_prefix("/dev/")
        processes = Tmux::Subprocess.output(["ps", "-ww", "-t", name, "-o", "pid=", "-o", "tpgid=", "-o", "args="])
        processes.to_s.each_line do |line|
          pid, group, command_line = line.split(" ", 3)
          return command_line&.chomp if pid == group
        end
        nil
      end

      def initialize(client, foreground: self.class.method(:foreground))
        @client = client
        @pane = client.pane
        @foreground = foreground
      end

      # Returns false when tmux refuses.
      def run(action) = !public_send(action).nil?

      # As the key of tmux that searches upwards does it. Nothing happens when its
      # prompt is open already.
      def search
        keys = @client.run("list-keys", "-T", "copy-mode") or return
        # The text can begin with a dash. An older tmux would take this for the text.
        separator = "-- " if keys.include?("-incremental -- ")
        @client.run("copy-mode", "-t", @pane, ";",
                    "command-prompt", "-b", "-i", "-t", @client.tty, "-I", "\#{pane_search_string}", "-T", "search",
                    "-p", "(search up)", "send-keys -X search-backward-incremental #{separator}\"%%\"")
      end

      def clear
        state = ask("\#{alternate_on} \#{pane_in_mode} \#{cursor_y} \#{pane_tty}") or return
        alternate, mode, row, tty = state.split
        return clear_history unless [alternate, mode] == %w[0 0] && shell?(@foreground.call(tty))

        @client.run("clear-history", "-t", @pane, ";", "send-keys", "-t", @pane, REDRAW) or return
        # tmux moves what the shell clears into the history.
        wait_for_change("0 #{row}")
        clear_history
      end

      # Leaves copy mode as it found it when there is no such prompt.
      def previous_prompt
        mode = ask("\#{pane_in_mode}") or return
        moved = go("previous-prompt")
        moved == false && mode.to_i.zero? ? leave_copy_mode : moved
      end

      # What comes after the last prompt is the end, and there nobody needs copy mode.
      def next_prompt
        mode = ask("\#{pane_in_mode}") or return
        return mode if mode.to_i.zero?

        moved = go("next-prompt")
        moved == false ? leave_copy_mode : moved
      end

      private

      def ask(format) = @client.run("display-message", "-p", "-t", @pane, format)
      def clear_history = @client.run("clear-history", "-t", @pane)
      def leave_copy_mode = @client.run("send-keys", "-X", "-t", @pane, "cancel")

      # Returns whether the cursor has moved, or nil.
      def go(command)
        look = ["display-message", "-p", "-t", @pane, PLACE]
        places = @client.run("copy-mode", "-t", @pane, ";", *look, ";", "send-keys", "-X", "-t", @pane, command, ";",
                             *look)
        places && places.lines.uniq.size > 1
      end

      # Whether the command line is that of a shell that waits for the user, and does
      # not run a script.
      def shell?(command_line)
        program, *options = command_line.to_s.split
        return false unless program && SHELLS.include?(File.basename(program).delete_prefix("-"))

        options.all? { |option| option.start_with?("-") && !option.match?(/\A-[^-]*c/) }
      end

      def wait_for_change(before)
        deadline = now + REDRAW_LIMIT
        sleep REDRAW_PAUSE while ask("\#{history_size} \#{cursor_y}")&.chomp == before && now < deadline
      end

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
