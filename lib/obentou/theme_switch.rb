# frozen_string_literal: true

module Obentou
  # Gives a terminal its colors: those of one theme, or of two that follow the
  # system. Tells the program when light becomes dark.
  class ThemeSwitch
    # The block is called when the system has changed the colors.
    def initialize(terminal, appearance: ->(&on_change) { Appearance.new(&on_change) }, &on_change)
      @terminal = terminal
      @create = appearance
      @on_change = on_change
    end

    # Takes the theme, or the two of them, from a configuration. The one of +show+
    # stays when only other settings have changed.
    def use(config)
      @shown = nil if config.theme_setting != @config&.theme_setting
      @config = config
      follow_system(!config.theme_pair.nil?)
      apply
    end

    # Another theme than the one of the configuration, with its changed colors.
    def show(theme)
      @shown = theme
      apply
    end

    def poll = @appearance&.poll
    def refresh = @appearance&.refresh

    def close
      @appearance&.close
      @appearance = nil
    end

    private

    def apply
      before = @terminal.palette.theme.dark?
      theme = @shown || theme_of_system
      @terminal.palette.apply(theme ? @config.color_theme(theme) : @config.color_theme)
      @terminal.report_color_scheme if @terminal.palette.theme.dark? != before
    end

    def follow_system(wanted)
      return close unless wanted
      return if @appearance

      @appearance = @create.call { system_changed }
    end

    def system_changed
      return unless @appearance

      @shown = nil
      apply
      @on_change&.call
    end

    def theme_of_system = @config.theme_pair&.[](@appearance&.scheme)
  end
end
