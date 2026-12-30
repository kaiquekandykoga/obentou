# frozen_string_literal: true

module Obentou
  module Tmux
    # What ~/.tmux.conf needs for everything that this terminal can do.
    module Configuration
      # The first version of tmux that knows each feature. tmux ignores what comes
      # after one that it does not know, so the newest are last. Neither "margins"
      # nor "rectfill" is here: other terminals with this TERM would show garbage,
      # and tmux 3.5 and newer ask the terminal for them.
      FEATURES = {
        "RGB" => "3.2", "ccolour" => "3.2", "clipboard" => "3.2", "cstyle" => "3.2", "extkeys" => "3.2",
        "focus" => "3.2", "overline" => "3.2", "strikethrough" => "3.2", "sync" => "3.2", "title" => "3.2",
        "usstyle" => "3.2", "osc7" => "3.3", "hyperlinks" => "3.4", "progressbar" => "3.7"
      }.freeze
      TERM = "xterm-256color"
      # The first version that gives Shift+Enter to a program that did not ask for such
      # keys, as a return. Older ones ask the terminal for the keys, and then lose them.
      KEYS_VERSION = "3.5"
      # A pattern, as tmux compares versions as text, and 3.10 comes after 3.5. The dot
      # that follows the version is in place of its end.
      LOSES_KEYS = "\#{m/r:^(next-)?3[.][0-4][^0-9],\#{version}.}"
      # An index makes a line that is read again replace itself. The option -q keeps
      # an older tmux quiet about what it does not know.
      SETTINGS = {
        "terminal-features" => "set -sq terminal-features[100] #{TERM}:#{FEATURES.keys.join(":")}",
        "extended-keys" => "set -sq extended-keys on",
        "focus-events" => "set -sq focus-events on",
        "allow-passthrough" => "set -gq allow-passthrough on",
        "update-environment" => "set -gq update-environment[100] #{RemoteControl::VARIABLE}"
      }.freeze
      # It begins with an empty line, in case the last one of the file has no end.
      TEXT = <<~TEXT.freeze

        # obentou: what the terminal can do. This counts for every terminal whose TERM
        # is #{TERM}. It takes effect when a client attaches.
        #{SETTINGS["terminal-features"]}
        # Keys such as Ctrl+Enter and Shift+Enter, for the programs that ask for them.
        # Before #{KEYS_VERSION}, tmux would lose them in all the others.
        %if "\#{?#{LOSES_KEYS},0,1}"
        #{SETTINGS["extended-keys"]}
        %endif
        # Tell programs when their pane gets or loses the focus.
        #{SETTINGS["focus-events"]}
        # Images (obentou icat) and the commands of the shell integration. With "all"
        # instead of "on", windows that are hidden can report their commands too.
        #{SETTINGS["allow-passthrough"]}
        # Lets "obentou @" find the window that a session is attached to.
        #{SETTINGS["update-environment"]}
      TEXT
    end
  end
end
