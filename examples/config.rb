# frozen_string_literal: true

# Copy this file to ~/.config/obentou/config.rb. It is plain Ruby: anything
# that Ruby can do, the configuration can do.
require "shellwords"

Obentou.configure do |config|
  # -- Looks ---------------------------------------------------------------
  config.font nil, size: 14, line_height: 1.1, ligatures: true # nil: the font of the system
  config.theme :light                                          # or :obentou (dark), :solarized_dark, :gruvbox
  # config.theme light: :light, dark: :obentou                 # follows the system
  config.colors cursor: "#c45a10", bright_blue: "#3270c2"
  config.window columns: 110, rows: 32, padding: 10
  config.cursor :bar, blink: true
  # A row below the terminal. The block runs once a second and has to be quick.
  # config.status_bar { |terminal| "#{terminal.cwd}  #{Time.now.strftime("%H:%M")}" }

  # -- Behaviour -----------------------------------------------------------
  config.scrollback 20_000
  config.copy_on_select false
  config.option_as_alt true                        # Option starts no accents on macOS
  config.env "EDITOR" => "vim"
  config.performance max_fps: 120, vsync: false
  config.notifications when: :unfocused, after: 10 # or :always, :never; seconds of a command, or nil
  config.command_marks true                        # exit status and duration beside the prompts
  config.confirm_paste true                        # before several lines go to a program that could run them
  config.confirm_quit true                         # while a program runs in the shell
  config.restore_session true                      # opens as the last window was closed; false: keeps no text
  # config.remote_control true                     # every program that runs as you can type into the shell

  # -- Keys ----------------------------------------------------------------
  config.bind "ctrl+shift+l", :clear
  config.bind("ctrl+shift+g") { |terminal| terminal.send_text("git status\n") }

  # The windows of tmux to pick from. It has no key of its own.
  config.bind "ctrl+shift+j", :tmux_sessions

  themes = Obentou::Theme.names.cycle
  config.bind("ctrl+shift+t") { |terminal| terminal.theme = themes.next }

  config.bind("ctrl+shift+s") do |terminal|
    terminal.screenshot(File.expand_path("~/obentou-#{Time.now.strftime("%Y%m%d-%H%M%S")}.png"))
  end

  # More for the hints to find. Without a block, the text is copied.
  config.hint(/BUG-\d+/) { |terminal, text| terminal.open_link("https://bugs.example.com/#{text}") }
end

# There can be more than one of these blocks.
Obentou.configure do |config|
  # -- Commands: for shells that mark them ---------------------------------
  # Copies the output of the last one that has failed.
  config.bind("ctrl+shift+e") do |terminal|
    failed = terminal.commands.reverse.find(&:failed?)
    terminal.copy(failed.output) if failed
  end

  # Unlike config.notifications, also while you look at the window.
  # config.on(:command_finished) do |terminal, command|
  #   terminal.notify("#{command.text} failed") if command.failed? && command.duration > 10
  # end

  # -- The command palette -------------------------------------------------
  config.command("Open dashboard") { |terminal| terminal.open_link("https://dashboard.example.com") }

  # A list to pick from. The names of directories and branches can come from
  # somebody else: the first goes to git without a shell, and the second is quoted.
  config.command("Switch branch") do |terminal|
    command = ["git", "-C", terminal.cwd || Dir.home, "branch", "--format=%(refname:short)"]
    branches = IO.popen(command, err: File::NULL, &:readlines).map(&:chomp)
    terminal.choose(branches, title: "Branch") do |branch|
      terminal.send_text("git switch #{Shellwords.escape(branch)}\n")
    end
  end

  # -- Events and timers ---------------------------------------------------
  config.on(:cwd) { |terminal, path| terminal.theme = path.include?("production") ? :obentou : :light }
  config.on(:notification) { |_, title, body| warn "#{title}: #{body}" }

  config.every(60 * 50) { |terminal| terminal.display("\r\n\e[1;33m🍱 Time for a break.\e[0m\r\n") }
end
