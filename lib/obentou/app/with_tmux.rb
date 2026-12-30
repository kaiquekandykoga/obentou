# frozen_string_literal: true

module Obentou
  class App
    # Works together with a tmux that runs directly in the window. One on another
    # computer, over ssh, is a program like any other.
    module WithTmux
      # Seconds that tmux gets while the window closes.
      CLOSING_LIMIT = 1
      # Seconds between two looks at a shell that still starts, and for all of them.
      SHELL_PAUSE = 0.1
      SHELL_LIMIT = 10
      # Removes what is in the line of a shell. Together with the command, it could
      # be another one.
      CLEAR_LINE = "\x15"

      # Does it in the active pane of tmux. Without one, and when it refuses, the
      # block runs. What is open in the window comes first.
      def in_pane(action, &fallback)
        return fallback.call unless @input.dialog.nil? && may_have_tmux?

        ask_tmux(->(client) { PaneActions.new(client).run(action) }) do |done|
          next if done

          guard("action", &fallback)
          redraw
        end
      end

      # Offers the windows of tmux, or its sessions when it does not run in the window.
      def tmux_sessions
        return choose_session unless may_have_tmux?

        ask_tmux(->(client) { [client, TmuxPlaces.panes(client)] }) do |client, entries|
          client ? choose_pane(client, entries) : choose_session
        end
      end

      private

      def step_tmux
        @tmux.step
        # The shell has started a program itself, such as another tmux.
        @input.dialog.close if @terminal.alternate? && @input.asks?(:reattach)
      end

      # Whether it is worth to ask, which takes a moment. Some systems, such as FreeBSD,
      # know no alternate screen for this terminal. Then the program in the foreground
      # counts, as far as the system tells which one it is.
      def may_have_tmux?
        return false if @session.nil?
        return true if @terminal.alternate?

        pid = @session.foreground or return false
        path = Tmux::Processes.executable(pid)
        path.nil? || File.basename(path).match?(Tmux::PROGRAM)
      end

      # Runs the block on the main thread with what +work+ returns for the client in
      # the window, or with nil. Returns false when too much waits already.
      def ask_tmux(work, &)
        tty = @session.tty
        @tmux.run(-> { Tmux.client_on(tty)&.then(&work) }, &)
      end

      # Whether the shell would run what is typed.
      def shell_waits? = !@session.nil? && !@session.closed? && !@session.busy? && !@terminal.alternate?

      # -- The list ----------------------------------------------------------

      def choose_pane(client, entries)
        return show_error("tmux does not answer") if entries.nil?

        offer_places(entries) do |target|
          @tmux.run(-> { client.run("switch-client", "-c", client.tty, "-t", target) }) do |output|
            show_error("tmux cannot go there") unless output
          end
        end
      end

      def choose_session
        return show_error("a shell has to wait at its prompt to attach to tmux") unless shell_waits?

        @tmux.run(-> { Tmux.default_server(ENV).then { |server| [server, server && TmuxPlaces.sessions(server)] } }) do
          |server, entries|
          next show_error("no tmux server is running") if entries.nil? || entries.empty?

          offer_places(entries) do |session|
            next show_error("a program is running in the shell") unless shell_waits?

            send_bytes("#{CLEAR_LINE}#{session.attach_command(server.socket_arguments)}\r")
          end
        end
      end

      # The user can have opened something else in the meantime.
      def offer_places(entries, &)
        @input.choose(entries, title: "tmux", action: :tmux_sessions, &) unless @input.dialog
      end

      # -- Closing and opening the window ------------------------------------

      # The session of the tmux that runs in the shell, for the next window.
      def attached_session
        return unless @session.busy? && may_have_tmux?

        tty = @session.tty
        client = @tmux.ask_now(CLOSING_LIMIT) { Tmux.client_on(tty) } or return
        SavedState::Attached.new(socket: client.socket_arguments, session: client.session)
      end

      # Offers the session that the last window had, when it is still there.
      def offer_session
        attached = @attached or return
        @attached = nil
        find = lambda do
          server = Tmux.default_server(ENV)&.with(socket_arguments: attached.socket)
          entries = server && TmuxPlaces.sessions(server)
          entries&.map(&:value)&.find { |session| session.name == attached.session }
        end
        @tmux.run(find) { |session| ask_to_attach(session, attached.socket) if session && untouched? }
      end

      # The user can have begun with something else.
      def untouched? = !@typed && @input.dialog.nil? && !@terminal.alternate?

      def ask_to_attach(session, socket)
        name = Input::PlainText.line(session.name, limit: TmuxPlaces::NAME_LIMIT)
        ask(:reattach, "Attach to the tmux session \"#{name}\" again?  return: attach   escape: cancel") do
          attach(session.attach_command(socket), now + SHELL_LIMIT)
        end
      end

      # The terminal keeps the line for a shell that still starts, but a program that
      # this one runs meanwhile, such as one that asks for a password, must not get it.
      def attach(command, deadline)
        return if @typed || @terminal.alternate? || now > deadline
        return send_bytes("#{command}\r") if shell_waits?

        after(SHELL_PAUSE) { attach(command, deadline) }
      end

      # Whoever begins to type does not want to attach, and no key gets lost.
      def answer_by_typing(event)
        typed = case event
                in [:key, press, :press | :repeat]
                  !press.silent? && !%i[return escape].include?(press.key) && binding_for(press) != :copy
                in [:text, _] | [:drop, _] then true
                in [:preedit, text] then !text.empty?
                else false
                end
        @input.dialog.close if typed
      end
    end
  end
end
