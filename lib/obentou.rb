# frozen_string_literal: true

require_relative "obentou/version"

module Obentou
  # Base class of every error raised on purpose by this library.
  class Error < StandardError; end

  # These need system libraries or a PTY, so they wait until they are used.
  autoload :Alerts, "#{__dir__}/obentou/alerts"
  autoload :App, "#{__dir__}/obentou/app"
  autoload :Appearance, "#{__dir__}/obentou/appearance"
  autoload :Cli, "#{__dir__}/obentou/cli"
  autoload :ConfigWatch, "#{__dir__}/obentou/config_watch"
  autoload :Doctor, "#{__dir__}/obentou/doctor"
  autoload :Font, "#{__dir__}/obentou/font"
  autoload :LocalHost, "#{__dir__}/obentou/local_host"
  autoload :Notifier, "#{__dir__}/obentou/notifier"
  autoload :RemoteControl, "#{__dir__}/obentou/remote_control"
  autoload :SavedState, "#{__dir__}/obentou/saved_state"
  autoload :Session, "#{__dir__}/obentou/session"
  autoload :ThemeSwitch, "#{__dir__}/obentou/theme_switch"
  autoload :Tmux, "#{__dir__}/obentou/tmux"
  autoload :Window, "#{__dir__}/obentou/window"

  # The entry point of configuration files.
  def self.configure = yield(Config.current)
end

require_relative "obentou/platform"
require_relative "obentou/native"
require_relative "obentou/width"
require_relative "obentou/color"
require_relative "obentou/theme"
require_relative "obentou/palette"
require_relative "obentou/style"
require_relative "obentou/sgr"
require_relative "obentou/parser"
require_relative "obentou/line"
require_relative "obentou/graphics"
require_relative "obentou/reflow"
require_relative "obentou/command"
require_relative "obentou/screen"
require_relative "obentou/terminal"
require_relative "obentou/gpu"
require_relative "obentou/input"
require_relative "obentou/api"
require_relative "obentou/config"
