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

    HOOKS = %i[
      start exit title bell cwd resize focus blur output notification command_started command_finished
    ].freeze
    NOTIFY_WHEN = %i[unfocused always never].freeze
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
      "cmd+ctrl+f" => :toggle_fullscreen, "cmd+f" => :search, "cmd+shift+o" => :hints,
      "cmd+up" => :previous_prompt, "cmd+down" => :next_prompt, "cmd+shift+a" => :select_output,
      "cmd+shift+c" => :copy_output, "cmd+shift+p" => :command_palette
    }.freeze
    OTHER_BINDINGS = {
      "ctrl+shift+c" => :copy, "ctrl+shift+v" => :paste, "shift+insert" => :paste, "ctrl+shift+k" => :clear,
      "ctrl+=" => :increase_font_size, "ctrl+shift+=" => :increase_font_size, "ctrl+plus" => :increase_font_size,
      "ctrl+-" => :decrease_font_size, "ctrl+0" => :reset_font_size, "ctrl+shift+r" => :reload_config,
      "ctrl+shift+q" => :quit, "f11" => :toggle_fullscreen, "ctrl+shift+f" => :search, "ctrl+shift+o" => :hints,
      "ctrl+shift+up" => :previous_prompt, "ctrl+shift+down" => :next_prompt, "ctrl+shift+a" => :select_output,
      "ctrl+shift+p" => :command_palette
    }.freeze

    class << self
      # The configuration that Obentou.configure changes.
      def current = @current ||= new

      # Reads a file. +path+ can be nil, for the defaults.
      def load(path)
        @current = new
        load_file(File.expand_path(path)) if path # Ruby looks for a relative name among its own files first.
        @files = path ? @parts : []
        @current
      rescue SystemExit, SignalException
        raise
      rescue Exception => e # rubocop:disable Lint/RescueException
        @files = files_to_correct(e, path)
        raise Invalid, "#{to_text(location(e, path))}: #{to_text(message_of(e))}"
      ensure
        @current = nil
      end

      # The other files that the configuration was read from. After a mistake,
      # these are all that can have to do with it, also when they are missing.
      def files = @files || []

      def default_path = default_location.then { |path| path if File.file?(path) }

      # Where the configuration is, or can be written.
      def default_location
        directory = ENV.fetch("XDG_CONFIG_HOME", "")
        # The specification says to ignore anything else.
        directory = File.join(Dir.home, ".config") unless directory.start_with?("/")
        File.join(directory, "obentou", "config.rb")
      end

      # Messages and the names of files can have the encoding of the locale.
      def to_text(string) = string.to_s.dup.force_encoding(Encoding::UTF_8).scrub

      private

      # The files that a configuration requires belong to it: Ruby has to read
      # them again too.
      def load_file(file)
        $LOADED_FEATURES.reject! { |feature| @parts.include?(feature) } if @parts
        before = $LOADED_FEATURES.dup
        Kernel.load(file)
      ensure
        @parts = parts_of(file, $LOADED_FEATURES - before)
      end

      # Ruby does not list a file that failed among those it has loaded.
      def files_to_correct(error, path)
        # A symbolic link has one name for Ruby, and another one in truth.
        failed = frames_of(error).flat_map { |frame| [frame.path, frame.absolute_path] }
        # The name of a file that is missing has no extension.
        failed.push(error.path, "#{error.path}.rb") if error.is_a?(LoadError) || error.is_a?(SyntaxError)
        parts_of(File.expand_path(path), files | @parts.to_a | failed.compact)
      rescue ArgumentError # The home of an unknown user.
        []
      end

      def location(error, path)
        file = File.realpath(File.expand_path(path))
        frames = frames_of(error)
        parts = parts_of(file, frames.filter_map(&:absolute_path).uniq)
        line = frames.find { |frame| parts.include?(frame.absolute_path) } or return path
        "#{line.absolute_path == file ? path : line.absolute_path}:#{line.lineno}"
      rescue SystemCallError, ArgumentError # There is no such file.
        path
      end

      # Where the configuration was when the error came. What has started this
      # program can be in a directory below the configuration too.
      def frames_of(error)
        error.backtrace_locations.to_a.take_while do |frame|
          frame.path != __FILE__ || frame.base_label != "load_file"
        end
      end

      # The +files+ that are the configuration +file+ or below its directory.
      # Libraries, and this program, can be there too.
      def parts_of(file, files)
        directory = File.join(File.dirname(File.realpath(file)), "")
        libraries = [File.dirname(__dir__), *$LOAD_PATH].map { |path| File.join(real_path(path.to_s), "") }
        files.select do |other|
          other == file || (other.start_with?(directory) && !real_path(other).start_with?(*libraries))
        end
      rescue SystemCallError # There is no such file.
        []
      end

      def real_path(path)
        File.realpath(path)
      rescue SystemCallError
        path
      end

      # Scripts can define this method, and the one of LoadError needs valid text.
      def message_of(error)
        error.message
      rescue StandardError
        Exception.instance_method(:to_s).bind_call(error)
      end
    end

    # +font_place+ is the line that chose the font: only the window can look for it.
    # +commands+ are those that a script adds to the palette, as blocks by their name.
    attr_reader :font_place, :font_family, :font_size, :line_height, :ligatures, :columns, :rows, :padding,
                :cursor_shape, :cursor_blink, :history_limit, :shell_command, :environment, :max_fps, :vsync,
                :alt_sends_escape, :copies_on_select, :bindings, :hooks, :timers, :hints, :theme_pair, :notify_when,
                :notify_after, :confirms_paste, :confirms_quit, :marks_commands, :commands, :status_block,
                :controlled_remotely, :restores_session

    def initialize
      font(nil)
      window
      cursor(:block)
      scrollback(10_000)
      performance
      copy_on_select(false)
      # On a Mac, Option types characters such as "é" and "€".
      option_as_alt(!Platform.macos?)
      notifications
      confirm_paste(true)
      confirm_quit(true)
      command_marks(true)
      remote_control(false)
      restore_session(true)
      @theme = Theme.default
      @color_changes = {}
      @environment = {}
      @hooks = Hash.new { |hooks, name| hooks[name] = [] }
      @timers = []
      @hints = {}
      @commands = {}
      @bindings = COMMON_BINDINGS.merge(Platform.macos? ? MACOS_BINDINGS : OTHER_BINDINGS)
                                 .transform_keys { |chord| Input::KeyPress.parse(chord) }
      @own_chords = {} # The ones that the user has bound.
    end

    # -- Settings ----------------------------------------------------------

    def font(family, size: 14, line_height: 1.0, ligatures: true)
      raise ArgumentError, "the name of a font is text, not #{family.inspect}" unless
        [NilClass, String, Symbol].include?(family.class)

      place = caller_locations(1, 1).first
      @font_place = "#{Config.to_text(place.path)}:#{place.lineno}" if @font_family != family&.to_s
      @font_family = family&.to_s
      @font_size = number(size, Api::FONT_SIZES)
      @line_height = number(line_height, 0.5..3.0)
      @ligatures = ligatures
    end

    # Goes back to the font of the system, in the same size.
    def forget_font
      @font_family = @font_place = nil
    end

    # One theme by its name, or two that follow the system.
    def theme(name = nil, light: nil, dark: nil)
      raise ArgumentError, "theme needs the name of a theme, or light: and dark:" unless
        name.nil? ^ (light.nil? && dark.nil?)
      raise ArgumentError, "theme needs both a light and a dark one" if name.nil? && (light.nil? || dark.nil?)

      # The light one is used as long as the system does not tell.
      pair = { light: Theme.fetch(light), dark: Theme.fetch(dark) } unless name
      @theme = pair ? pair[:light] : Theme.fetch(name)
      @theme_pair = pair
    end

    # What +theme+ has chosen: one theme, or a pair.
    def theme_setting = @theme_pair || @theme

    # Changes colors of the theme by name: foreground, red, bright_red...
    def colors(**changes)
      changes.each do |name, color|
        @color_changes[known("color name", name, Palette::SPECIAL + COLOR_NAMES)] = Color.parse(color)
      end
    end

    # A theme with the changed colors.
    def color_theme(theme = @theme)
      special, ansi = @color_changes.partition { |name, _| Palette::SPECIAL.include?(name) }.map(&:to_h)
      colors = theme.ansi.each_with_index.map { |color, index| ansi.fetch(COLOR_NAMES[index], color) }
      theme.with(**special, ansi: colors.freeze)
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
      program, *arguments = command
      raise ArgumentError, "the program is text, or an array of it and its name, not #{program.inspect}" if
        program.is_a?(Array) && program.size != 2
      raise ArgumentError, "an argument of the program is text, not #{arguments.grep(Array).first.inspect}" if
        arguments.any?(Array)

      words = command.map { |word| word.is_a?(Array) ? word.map { |part| without_nul(part) } : without_nul(word) }
      @shell_command = (words if command.any?)
    end

    # A variable that is nil is removed.
    def env(variables)
      example = 'env("EDITOR" => "vim")'
      pairs = Hash.try_convert(variables) or # ENV is no Hash, but can be one.
        raise ArgumentError, "env needs names and values, as in #{example}, not #{variables.inspect}"

      changes = pairs.to_h { |name, value| [without_nul(name), value&.then { without_nul(value) }] }
      wrong = changes.keys.find { |name| name.empty? || name.include?("=") }
      raise ArgumentError, "a variable cannot have the name #{wrong.inspect}" if wrong

      @environment = @environment.merge(changes)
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

    # Shows what programs tell, and that a command has ended which took longer
    # than +after+ seconds (nil or false: never).
    def notifications(when: :unfocused, after: 10)
      @notify_when = known("time for notifications", binding.local_variable_get(:when), NOTIFY_WHEN)
      @notify_after = (number(after, 0..) if after)
    end

    # Asks before several lines are pasted that a program could run at once.
    def confirm_paste(enabled)
      @confirms_paste = enabled
    end

    # Asks before the end of a window in which a program runs.
    def confirm_quit(enabled)
      @confirms_quit = enabled
    end

    # Shows beside a prompt whether its command worked, and how long it took.
    def command_marks(enabled)
      @marks_commands = enabled
    end

    # Lets other programs of the user control the terminal through a socket.
    # Whoever can write to it can type into the shell.
    def remote_control(enabled)
      @controlled_remotely = enabled
    end

    # Opens a window as the last one was closed: its size and place, its text and
    # the directory. The text is kept in a file that only the user can read.
    def restore_session(enabled)
      @restores_session = enabled
    end

    # -- Scripting ---------------------------------------------------------

    # Runs an action of Api::ACTIONS, or a block, when a chord is pressed.
    def bind(chord, action = nil, &block)
      action ||= block or raise ArgumentError, "bind needs an action or a block"
      press = Input::KeyPress.parse(chord)
      @bindings[press] = action.respond_to?(:call) ? action : named_action(action)
      @own_chords[press] = true
    end

    def unbind(chord)
      press = Input::KeyPress.parse(chord)
      @own_chords.delete(press)
      @bindings.delete(press)
    end

    # A chord can have the sign that Shift gives, as "ctrl+?" does. The default
    # bindings have "+" and the keys that give it on their own, so that each can
    # be removed: only a "+" that the user has bound stands for the others too.
    def binding_for(press)
      press = press.with(right_alt: false)
      sign = press.character
      return @bindings[press] if @bindings.key?(press) || sign == press.key

      with_sign = press.with(key: sign)
      chords = [with_sign, with_sign.with(modifiers: press.modifiers ^ Input::KeyPress::SHIFT)]
      known = sign == "+" ? @own_chords : @bindings
      @bindings[chords.find { |chord| known.key?(chord) }]
    end

    # Finds more on the screen for the hints. The block gets the terminal and the
    # text that was chosen. Without a block, the text is copied.
    def hint(pattern, &block)
      raise ArgumentError, "hint needs a regular expression, not #{pattern.inspect}" unless pattern.is_a?(Regexp)

      @hints[pattern] = block
    end

    # Adds an entry to the command palette, which runs the block with the
    # terminal. The last one with the same name counts.
    def command(name, &block)
      raise ArgumentError, "command needs a name, not #{name.inspect}" if name.to_s.strip.empty?
      raise ArgumentError, "command needs a block" unless block

      @commands[name.to_s] = block
    end

    # Adds a row below the terminal. The block gets the terminal and returns the
    # text of the row, about once a second and when something has changed.
    def status_bar(&block)
      raise ArgumentError, "status_bar needs a block" unless block

      @status_block = block
    end

    # Runs a block with the terminal, and what happened, on every event.
    def on(event, &block)
      name = known("event", event, HOOKS)
      raise ArgumentError, "on needs a block" unless block

      @hooks[name] << block
    end

    # Runs a block again and again, with a pause in seconds.
    def every(seconds, &block)
      raise ArgumentError, "a timer needs a positive number of seconds, not #{seconds.inspect}" unless
        seconds.is_a?(Numeric) && seconds.positive? && seconds.finite?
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

    # The system takes the first NUL byte for the end.
    def without_nul(value)
      value.to_s.tap do |text|
        raise ArgumentError, "#{text.inspect} can have no NUL byte" if text.include?("\0")
      end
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
