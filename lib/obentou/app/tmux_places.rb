# frozen_string_literal: true

module Obentou
  class App
    # Where a tmux can take the user, as entries of a list. The names can come from
    # any program: tmux only gets its own numbers for what they stand for.
    module TmuxPlaces
      # Characters of a name.
      NAME_LIMIT = 80
      CURRENT = "current"
      # tmux escapes the names, with their spaces, as for a shell. A control character
      # is no separator: versions 3.4 and 3.5 print it as digits.
      PANE_FORMAT = "\#{session_id} \#{window_id} \#{pane_id} \#{session_activity} \#{pane_active} \#{window_panes} " \
                    "\#{window_index} \#{pane_index} \#{q:session_name} \#{q:window_name} " \
                    "\#{q:pane_current_command} \#{q:pane_current_path}"
      ESCAPED = /((?:\\.|[^\\ ])*+)/
      # A line break in the directory can end the line, also between a backslash and it.
      PANE = /\A(\$\d+) (@\d+) (%\d+) (\d+) ([01]) (\d+) (\d+) (\d+) #{ESCAPED} #{ESCAPED} #{ESCAPED} #{ESCAPED}\\?\z/
      SESSION_FORMAT = "\#{session_id} \#{session_activity} \#{session_windows} \#{session_attached} \#{session_name}"
      SESSION = /\A(\$\d+) (\d+) (\d+) (\d+) (.+)\z/

      Pane = Data.define(:session_id, :window_id, :id, :activity, :active, :count, :window_index, :index,
                         :session, :window, :program, :directory) do
        def window_target = "#{session_id}:#{window_id}"
        def target = "#{window_target}.#{id}"
        def window_text = "#{session}  #{window_index}: #{window}"

        def text
          number = count > 1 ? "#{window_index}.#{index}" : window_index
          ["#{session}  #{number}: #{window}", *(program unless program == window), directory].join("  ")
        end
      end

      Session = Data.define(:id, :name) do
        # What a shell has to run. Its line has the name rather than the number, as
        # the user can read it.
        def attach_command(socket_arguments)
          socket = socket_arguments == Tmux::DEFAULT_SOCKET ? [] : socket_arguments.map { |word| quote(word) }
          ["tmux", *socket, "attach-session", "-t", quote(target)].join(" ")
        end

        private

        # tmux has its own meaning for some characters in a target.
        def target
          return id if name.match?(/[$:]/) # Version 3.4 also prints another name for a "$".

          name.match?(/[.%]/) ? "=#{name}:" : "=#{name}"
        end

        # As sh, bash, zsh and fish understand it: fish knows backslashes in quotes.
        def quote(word) = "'#{word.gsub(/['\\]/) { |sign| "'\\#{sign}'" }}'"
      end

      class << self
        # Every window that the server of a client has, and its panes when there are
        # several. The value of an entry is a target. Returns nil without an answer.
        def panes(client)
          output = client.run("list-panes", "-a", "-F", PANE_FORMAT) or return
          panes = output.each_line(chomp: true).filter_map { |line| read_pane(line) }
          panes.group_by(&:session_id).values
               .sort_by.with_index { |members, index| [latest(client, members), -members.first.activity, index] }
               .flat_map { |members| members.group_by(&:window_id).values.flat_map { |panes| window(client, panes) } }
        end

        # The sessions of a server. The value of an entry is a Session.
        def sessions(server)
          output = server.run("list-sessions", "-F", SESSION_FORMAT) or return
          found = output.each_line(chomp: true).filter_map { |line| line.match(SESSION)&.captures }
          found.sort_by.with_index { |(_, activity), index| [-activity.to_i, index] }.map { |parts| session(*parts) }
        end

        private

        # Clocks of whole seconds do not tell which one the user sees.
        def latest(client, panes) = panes.any? { |pane| current?(client, pane) } ? 0 : 1

        # A window can be in several sessions.
        def current?(client, pane) = pane.id == client.pane && pane.session == plain(client.session)

        def session(id, _activity, windows, users, name)
          note = [windows == "1" ? "1 window" : "#{windows} windows", *("attached" unless users == "0")].join(", ")
          Input::ListDialog::Entry.new(text: name, note:, value: Session.new(id:, name:))
        end

        def window(client, panes)
          return panes.map { |pane| entry(client, pane) } if panes.one?

          note = ["#{panes.size} panes", *(CURRENT if panes.any? { |pane| current?(client, pane) })].join(", ")
          first = panes.first
          [Input::ListDialog::Entry.new(text: first.window_text, note:, value: first.window_target),
           *panes.map { |pane| entry(client, pane) }]
        end

        def entry(client, pane)
          note = CURRENT if current?(client, pane)
          Input::ListDialog::Entry.new(text: pane.text, note:, value: pane.target)
        end

        def read_pane(line)
          *numbers, session, window, program, directory = line.match(PANE)&.captures
          return unless directory

          session, window, program, directory =
            [session, window, program, directory].map { |text| text.gsub(/\\(.)/, '\1') }
          Pane.new(*numbers.first(3), numbers[3].to_i, numbers[4] == "1", numbers[5].to_i, *numbers.last(2),
                   plain(session), plain(window), plain(program), short_path(directory))
        end

        def plain(text) = Input::PlainText.line(text, limit: NAME_LIMIT)

        def short_path(path)
          home = Dir.home
          path = path.sub(home, "~") if path == home || path.start_with?("#{home}/")
          Input::PlainText.line(path)
        rescue ArgumentError
          Input::PlainText.line(path) # Nobody knows the home of the user.
        end
      end
    end
  end
end
