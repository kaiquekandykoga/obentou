# frozen_string_literal: true

# Copy this file to ~/.config/obentou/config.rb. It is plain Ruby: anything
# that Ruby can do, the configuration can do.
Obentou.configure do |config|
  # -- Looks ---------------------------------------------------------------
  config.font nil, size: 14, line_height: 1.1, ligatures: true # nil: the font of the system
  config.theme :light                                          # or :obentou (dark), :solarized_dark, :gruvbox
  config.colors cursor: "#c8641b", bright_blue: "#3f7ac4"
  config.window columns: 110, rows: 32, padding: 10
  config.cursor :bar, blink: true

  # -- Behaviour -----------------------------------------------------------
  config.scrollback 20_000
  config.copy_on_select false
  config.option_as_alt true
  config.env "EDITOR" => "vim"
  config.performance max_fps: 120, vsync: false

  # -- Keys ----------------------------------------------------------------
  config.bind "ctrl+shift+l", :clear
  config.bind("ctrl+shift+g") { |terminal| terminal.send_text("git status\n") }

  themes = Obentou::Theme.names.cycle
  config.bind("ctrl+shift+t") { |terminal| terminal.theme = themes.next }

  config.bind("ctrl+shift+s") do |terminal|
    terminal.screenshot(File.expand_path("~/obentou-#{Time.now.strftime("%Y%m%d-%H%M%S")}.png"))
  end

  # -- Events and timers ---------------------------------------------------
  config.on(:cwd) { |terminal, path| terminal.theme = path.include?("production") ? :obentou : :light }

  config.every(60 * 50) do |terminal|
    terminal.display("\r\n\e[1;33m🍱 Time for a break.\e[0m\r\n")
  end
end
