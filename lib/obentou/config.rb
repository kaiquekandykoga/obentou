# frozen_string_literal: true

module Obentou
  # The settings of a terminal. A configuration file is plain Ruby:
  #
  #   Obentou.configure do |config|
  #     config.font "Menlo", size: 14
  #     config.bind("ctrl+shift+g") { |terminal| terminal.send_text("git status\n") }
  #   end
  class Config
    class Invalid < Error; end

    HOOKS = %i[start exit title bell cwd resize focus blur output].freeze
    # In the order of the palette.
    COLOR_NAMES = ["", "bright_"].flat_map do |prefix|
      %w[black red green yellow blue magenta cyan white].map { |name| :"#{prefix}#{name}" }
    end.freeze
    CURSOR_SHAPES = %i[block underline bar].freeze

    COMMON_BINDINGS = { "shift+pageup" => :scroll_page_up, "shift+pagedown" => :scroll_page_down,
                        "shift+home" => :scroll_to_top, "shift+end" => :scroll_to_bottom }.freeze
    MACOS_BINDINGS = {
      "cmd+c" => :copy, "cmd+v" => :paste, "cmd+k" => :clear, "cmd+=" => :increase_font_size,
      "cmd+shift+=" => :increase_font_size, "cmd+plus" => :increase_font_size, "cmd+-" => :decrease_font_size,
      "cmd+0" => :reset_font_size, "cmd+shift+r" => :reload_config, "cmd+q" => :quit, "cmd+w" => :quit,
      "cmd+ctrl+f" => :toggle_fullscreen
    }.freeze
    OTHER_BINDINGS = {
      "ctrl+shift+c" => :copy, "ctrl+shift+v" => :paste, "shift+insert" => :paste, "ctrl+shift+k" => :clear,
      "ctrl+=" => :increase_font_size, "ctrl+shift+=" => :increase_font_size, "ctrl+plus" => :increase_font_size,
      "ctrl+-" => :decrease_font_size, "ctrl+0" => :reset_font_size, "ctrl+shift+r" => :reload_config,
      "ctrl+shift+q" => :quit, "f11" => :toggle_fullscreen
    }.freeze

    class << self
      # The configuration that Obentou.configure changes.
      def current = @current ||= new

      # Reads a file. +path+ can be nil, for the defaults.
      def load(path)
        @current = new
        # Ruby looks for a relative name among its own files first.
        Kernel.load(File.expand_path(path)) if path
        @current
      rescue StandardError, ScriptError, SystemStackError => e
        message = e.message.dup.force_encoding(Encoding::UTF_8).scrub
        raise Invalid, "#{location(e, path)}: #{message}"
      ensure
        @current = nil
      end

      def default_path
        directory = ENV.fetch("XDG_CONFIG_HOME", "")
        # The specification says to ignore anything else.
        directory = File.join(Dir.home, ".config") unless directory.start_with?("/")
        path = File.join(directory, "obentou", "config.rb")
        path if File.file?(path)
      end

      private

      def location(error, path)
        file = File.realpath(File.expand_path(path))
        line = error.backtrace_locations&.find { |frame| frame.absolute_path == file }
        line ? "#{path}:#{line.lineno}" : path
      rescue SystemCallError, ArgumentError # There is no such file.
        path
      end
    end

    attr_reader :font_family, :font_size, :line_height, :ligatures, :columns, :rows, :padding, :cursor_shape,
                :cursor_blink, :history_limit, :command, :environment, :max_fps, :vsync, :alt_sends_escape,
                :copies_on_select, :bindings, :hooks, :timers

    def initialize
      font(nil)
      window
      cursor(:block)
      scrollback(10_000)
      performance
      copy_on_select(false)
      # On a Mac, Option types characters such as "é" and "€".
      option_as_alt(!Platform.macos?)
      @theme = Theme.default
      @color_changes = {}
      @environment = {}
      @hooks = Hash.new { |hooks, name| hooks[name] = [] }
      @timers = []
      @bindings = {}
      COMMON_BINDINGS.merge(Platform.macos? ? MACOS_BINDINGS : OTHER_BINDINGS).each { |chord, name| bind(chord, name) }
    end

    # -- Settings ----------------------------------------------------------

    def font(family, size: 14, line_height: 1.0, ligatures: true)
      raise ArgumentError, "the name of a font is text, not #{family.inspect}" unless
        [NilClass, String, Symbol].include?(family.class)

      @font_family = family&.to_s
      @font_size = number(size, Api::FONT_SIZES)
      @line_height = number(line_height, 0.5..3.0)
      @ligatures = ligatures
    end

    def theme(name)
      @theme = Theme.fetch(name)
    end

    # Changes colors of the theme by name: foreground, red, bright_red...
    def colors(**changes)
      changes.each do |name, color|
        @color_changes[known("color name", name, Palette::SPECIAL + COLOR_NAMES)] = Color.parse(color)
      end
    end

    # The theme with the changed colors.
    def color_theme
      special, ansi = @color_changes.partition { |name, _| Palette::SPECIAL.include?(name) }.map(&:to_h)
      colors = @theme.ansi.each_with_index.map { |color, index| ansi.fetch(COLOR_NAMES[index], color) }
      @theme.with(**special, ansi: colors.freeze)
    end

    def window(columns: 100, rows: 30, padding: 8)
      @columns = whole_number(columns, 2..1000)
      @rows = whole_number(rows, 1..1000)
      @padding = whole_number(padding, 0..200)
    end

    def cursor(shape, blink: true)
      @cursor_shape = known("cursor", shape, CURSOR_SHAPES)
      @cursor_blink = blink
    end

    def scrollback(lines)
      @history_limit = whole_number(lines, 0..10_000_000)
    end

    # The program to run instead of the login shell. The first word can be an
    # array of the program and the name that it is told. Without a program, the
    # login shell runs.
    def shell(*command)
      words = command.map { |word| word.is_a?(Array) ? word.map(&:to_s) : word.to_s }
      @command = (words if command.any?)
    end

    # A variable that is nil is removed.
    def env(variables)
      @environment = @environment.merge(variables.to_h { |name, value| [name.to_s, value&.to_s] })
    end

    # Without +vsync+, a frame is shown as soon as it is ready.
    def performance(max_fps: 120, vsync: false)
      @max_fps = number(max_fps, 1..1000)
      @vsync = vsync
    end

    def option_as_alt(enabled)
      @alt_sends_escape = enabled
    end

    def copy_on_select(enabled)
      @copies_on_select = enabled
    end

    # -- Scripting ---------------------------------------------------------

    # Runs an action of Api::ACTIONS, or a block, when a chord is pressed.
    def bind(chord, action = nil, &block)
      action ||= block or raise ArgumentError, "bind needs an action or a block"
      @bindings[Input::KeyPress.parse(chord)] = action.respond_to?(:call) ? action : named_action(action)
    end

    def unbind(chord) = @bindings.delete(Input::KeyPress.parse(chord))

    # A chord can have the sign that Shift gives, as "ctrl+?" does. "+" has
    # bindings of its own for both keys, so that each can be removed.
    def binding_for(press)
      press = press.with(right_alt: false)
      sign = press.character
      return @bindings[press] if @bindings.key?(press) || [press.key, "+"].include?(sign)

      with_sign = press.with(key: sign)
      @bindings[with_sign] || @bindings[with_sign.with(modifiers: press.modifiers ^ Input::KeyPress::SHIFT)]
    end

    # Runs a block with the terminal, and what happened, on every event.
    def on(event, &block)
      name = known("event", event, HOOKS)
      raise ArgumentError, "on needs a block" unless block

      @hooks[name] << block
    end

    # Runs a block again and again, with a pause in seconds.
    def every(seconds, &block)
      raise ArgumentError, "a timer needs a positive number of seconds" unless
        seconds.positive? && seconds.finite?
      raise ArgumentError, "every needs a block" unless block

      @timers << [seconds, block]
    end

    private

    def named_action(name)
      Api::ACTIONS.find { |action| action.to_s == name.to_s } or raise ArgumentError, "unknown action: #{name}"
    end

    def known(kind, name, names)
      names.find { |known| known.to_s == name.to_s } or
        raise ArgumentError, "unknown #{kind}: #{name} (known: #{names.join(", ")})"
    end

    def number(value, range)
      return value if value.is_a?(Numeric) && range.cover?(value)

      raise ArgumentError, "#{value.inspect} is not a number in #{range}"
    end

    # Programs are told these numbers, and they are the size of arrays.
    def whole_number(value, range)
      whole = number(value, range).to_i
      return whole if whole == value

      raise ArgumentError, "#{value.inspect} is not a whole number in #{range}"
    end
  end
end
