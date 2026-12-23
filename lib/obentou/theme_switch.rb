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

    # Takes the theme, or the two of them, from a configuration.
    def use(config)
      @config = config
      follow_system(!config.theme_pair.nil?)
      show(theme_of_system || config.theme_pair&.fetch(:light))
    end

    # Another theme than the one of the configuration, with its changed colors.
    def show(theme = nil)
      before = @terminal.palette.theme.dark?
      @terminal.palette.apply(theme ? @config.color_theme(theme) : @config.color_theme)
      @terminal.report_color_scheme if @terminal.palette.theme.dark? != before
    end

    def poll = @appearance&.poll
    def refresh = @appearance&.refresh

    def close
      @appearance&.close
      @appearance = nil
    end

    private

    def follow_system(wanted)
      return close unless wanted
      return if @appearance

      @appearance = @create.call { system_changed }
    end

    def system_changed
      return unless @appearance

      show(theme_of_system)
      @on_change&.call
    end

    def theme_of_system = @config.theme_pair&.[](@appearance&.scheme)
  end
end
