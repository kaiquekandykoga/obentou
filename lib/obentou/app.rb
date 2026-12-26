# frozen_string_literal: true

require_relative "app/remote"
require_relative "app/saved_looks"
require_relative "app/scripts"
require_relative "app/sizes"
require_relative "app/status_bar"
require_relative "app/title_and_clipboard"

module Obentou
  # A terminal in a window: connects the program, the emulator, the renderer
  # and the user. Everything here runs on the main thread.
  class App
    include SavedLooks
    include Scripts
    include Sizes
    include TitleAndClipboard

    # How long output is processed before the window gets a turn.
    OUTPUT_BUDGET = 0.006
    BLINK_INTERVAL = 0.53
    # Of the window, until a program gives it another one.
    TITLE = "obentou"
    # A program that forgets to end a synchronized update must not freeze us.
    SYNCHRONIZED_LIMIT = 0.15
    SYNCHRONIZED_END = "\e[?2026l".b.freeze
    # A program that was stopped cannot say that its work does not go on.
    PROGRESS_LIMIT = 15
    # What the text of the status bar can depend on.
    STATUS_EVENTS = %i[title cwd command_started command_finished].freeze
    # What the menu that SDL makes on macOS has for Quit and Close.
    MENU_KEYS = %w[cmd+q cmd+w].map { |chord| Input::KeyPress.parse(chord) }.freeze

    attr_reader :config, :terminal, :api, :font_size

    # The block returns the configuration again when it is reloaded. Without
    # it, +config_path+ is read. That file, which can be written later, is
    # watched with those that it requires: a change reloads the configuration.
    # A +problem+ is a message to show at the start. With +command_required+, the
    # login shell does not stand in for a command that cannot run. With a
    # +saved_state+, the window opens as the last one was closed.
    def initialize(config, config_path: nil, hidden: false, problem: nil, command_required: false, saved_state: nil,
                   &load_config)
      @config = config
      @load_config = load_config || -> { Config.load(config_path) }
      @watch = ConfigWatch.new(config_path) { Config.files } if config_path
      @hidden = hidden
      @problems = [*problem]
      @command_required = command_required
      @saved_state = saved_state
      @api = Api.new(self)
      @timers = []
      @status_bar = StatusBar.new(self)
      @remote = Remote.new(self) { @window.wake_up }
      @font_size = config.font_size
      @shown_title = TITLE
      @focused = true
      @blink = true
      @blinking = false # What begins to blink is visible first.
      @dirty = true
      @changes = 0
      @next_frame = @next_blink = 0
    end

    # Returns the exit status of the program.
    def run
      open_window
      restore_state
      start_session
      @problems.each { |message| show_error(message) }
      start_timers
      run_hooks(:start)
      handle_early_events
      step until @done
      run_hooks(:exit)
      @session.exit_status || 0
    rescue Interrupt
      130
    rescue StandardError
      @failed = true # What the window shows can be the reason.
      raise
    ensure
      close
    end

    # -- Used by scripts and input -----------------------------------------

    # For everything that looks different now, but for the blinking.
    def redraw
      @changes += 1
      @dirty = true
    end

    def focused? = @focused
    def quit = @done = true
    def send_bytes(bytes) = @session&.write(bytes)
    def selection = @input.selection
    def toggle_fullscreen = @window.toggle_fullscreen
    def binding_for(press) = @config.binding_for(press)
    def binding?(press) = !binding_for(press).nil?
    def search = @input.search
    def hints = @input.hints
    def ask(kind, question, &) = @input.ask(kind, question, &)
    def command_palette = @input.command_palette
    def notify(title, body) = @alerts.show(title, body)

    # Offers the items by their text, and runs the block with the one that the user picks.
    def choose(items, title, &block)
      entries = items.map { |item| Input::ListDialog::Entry.new(text: item.to_s, value: item) }
      @input.choose(entries, title:) { |item| guard("choice") { block.call(item) } }
    end

    def show_theme(theme)
      @themes.show(theme)
      @status_bar.change
    end

    def selection=(selection)
      @input.selection = selection
    end

    def font_size=(size)
      return if size == @font_size

      use_fonts(open_fonts(@config, size))
      @font_size = size
      fit_grid
    end

    def capture = @renderer.capture(@terminal, view)

    # Everything that can fail comes first: a mistake changes nothing. The size
    # that the user has chosen stays when only other settings have changed.
    def reload_config
      config = @watch ? @watch.reading(&@load_config) : @load_config.call
      size = config.font_size == @config.font_size ? @font_size : config.font_size
      fonts = open_fonts(config, size)
      @config = config
      @font_size = size
      apply_config
      use_fonts(fonts)
      fit_grid
      @window.vsync = config.vsync
      start_timers
      problem = @remote.use(config.controlled_remotely)
      show_error(problem) if problem
    rescue Error => e
      show_error(e.message)
    end

    private

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # -- Start and end -----------------------------------------------------

    def open_window
      @window = Window.new(width: 800, height: 500, title: TITLE, hidden: @hidden, vsync: @config.vsync)
      @renderer = Gpu::Renderer.new
      @terminal = Terminal.new(cols: @config.columns, rows: @config.rows, history_limit: @config.history_limit,
                               local_host: LocalHost.new)
      @alerts = Alerts.new(self)
      @themes = ThemeSwitch.new(@terminal) { colors_changed }
      Graphics::Decoder.fallback = Native::SdlImage.method(:decode) if Native::SdlImage.load
      apply_config
      use_fonts(open_first_fonts)
      @window.resize(*window_size)
      fit_grid
    end

    def apply_config
      @themes.use(@config)
      @terminal.history_limit = @config.history_limit
      @terminal.set_default_cursor(@config.cursor_shape, blink: @config.cursor_blink)
      @window.option_composes = !@config.alt_sends_escape
      @input ||= Input::Controller.new(self)
      @status_bar.use(@config.status_block)
      redraw
    end

    # The socket is there before a program can look for it.
    def start_session
      @window.on_resize { resize_while_dragging }
      @problems.push(*@remote.use(@config.controlled_remotely))
      @session = open_session(@config.shell_command)
      @terminal.on_reply { |bytes| @session.write(bytes) }
      @terminal.on_event { |name, *arguments| terminal_event(name, *arguments) }
    end

    def close
      save_state
    ensure
      @remote.close
      @session&.close
      @themes&.close
      @fonts&.close
      write_clipboard # An exit hook can show text that copies.
      @window&.close
    end

    # -- Main loop ---------------------------------------------------------

    def step
      handle_events(@window.wait_events(timeout))
      @themes.poll
      read_output
      @input.step
      @remote.step
      run_timers
      @dirty = true if @status_bar.step(now)
      update_blink
      update_progress
      limit_synchronized_update
      draw if @dirty && now >= frame_time
      show_title
      write_clipboard
      update_directory
      quit if @session.closed? && !@session.output?
    end

    # Milliseconds until something has to happen, or nil.
    def timeout
      return 0 if @session.output? || @input.dialog&.waiting? || @remote.request?

      times = @timers.map(&:time)
      times << @next_blink if blinking?
      times << @progress_end
      times << @directory_time
      times << @status_bar.time
      times << (@dirty ? frame_time : @next_picture)
      times.compact.min&.then { |time| ((time - now) * 1000).clamp(0, 60_000).ceil }
    end

    def handle_events(events)
      # The menu of macOS also reports its keys as an end of the window. What they are
      # bound to decides.
      events -= [[:quit]] if events.any? { |event| quits?(event) || in_menu?(event) }
      @input.start_batch
      events.each { |event| handle_event(event) }
      @input.end_batch
    end

    def quits?((name, press, action)) = name == :key && action != :release && binding_for(press) == :quit

    def in_menu?((name, press, action))
      Platform.macos? && name == :key && action != :release && MENU_KEYS.include?(press)
    end

    def handle_event(event)
      case event
      in [:key, press, :release] then @input.key(press, :release)
      in [:key, press, action] then show_cursor { @input.key(press, action) }
      in [:text, text] then show_cursor { @input.text(text) }
      in [:preedit, text] then @input.preedit = text
      in [:mouse_down, button, x, y, clicks] then @input.mouse_down(button, *to_grid(x, y), clicks, @window.modifiers)
      in [:mouse_up, button, x, y, _] then @input.mouse_up(button, *to_grid(x, y), @window.modifiers)
      in [:mouse_move, x, y] then @input.mouse_move(*to_grid(x, y), @window.modifiers)
      in [:wheel, up, *right] then @input.wheel(up, @window.modifiers, *right)
      in [:drop, path] then @input.drop(path)
      in [:resize] then fit_grid
      in [:redraw] then redraw
      in [:focus, focused] then change_focus(focused)
      in [:quit] then request_quit
      end
    end

    # The user wants to quit. Asking twice is an answer.
    def request_quit
      return quit if !@config.confirms_quit || @input.asks?(:quit) || !@session&.busy?

      ask(:quit, "A program is still running.  return: quit   escape: cancel") { quit }
    end

    def to_grid(x, y)
      scale = self.scale
      [(x * scale) - padding, (y * scale) - padding]
    end

    def change_focus(focused)
      @focused = focused
      @blinking = false
      @themes.refresh if focused
      @input.release_keys unless focused
      send_bytes(focused ? "\e[I" : "\e[O") if @terminal.mode?(:focus_events)
      run_hooks(focused ? :focus : :blur)
      @status_bar.change
      redraw
    end

    def read_output
      deadline = now + OUTPUT_BUDGET
      while (chunk = @session.take)
        feed(chunk)
        run_hooks(:output, chunk) if @config.hooks.key?(:output)
        redraw
        expect_directory
        break if now > deadline
      end
    end

    # Output often has the end of one synchronized update and the start of the
    # next. The finished one is drawn in between, when it is time for a frame.
    def feed(chunk)
      if @synchronized_until && (index = chunk.rindex(SYNCHRONIZED_END))
        size = index + SYNCHRONIZED_END.bytesize
        @terminal.feed(chunk.byteslice(0, size))
        limit_synchronized_update
        draw if now >= frame_time
        chunk = chunk.byteslice(size..)
      end
      @terminal.feed(chunk)
    end

    def terminal_event(name, *arguments)
      case name
      when :clipboard then return @copied = arguments.first
      when :notification then @alerts.program(*arguments)
      when :command_finished then @alerts.command_finished(*arguments)
      when :progress then @progress_end = (now + PROGRESS_LIMIT if arguments.first)
      end
      @status_bar.change if STATUS_EVENTS.include?(name)
      arguments.map! { |argument| argument.is_a?(Command) ? Api::Command.new(@terminal, argument) : argument }
      run_hooks(name, *arguments)
    end

    # -- Drawing -----------------------------------------------------------

    def colors_changed
      @status_bar.change
      redraw
    end

    def limit_synchronized_update
      @synchronized_until = (@synchronized_until || (now + SYNCHRONIZED_LIMIT) if @terminal.synchronized?)
    end

    # When the next frame can be drawn.
    def frame_time = [@next_frame, @synchronized_until || 0].max

    def draw
      @dirty = false
      @synchronized_until = nil
      @renderer.draw(@terminal, view)
      @window.swap
      time = now
      @next_frame = time + (1.0 / @config.max_fps)
      @next_picture = @renderer.next_frame_in&.then { |delay| time + (delay / 1000.0) }
      place_input_method
    end

    def view
      width, height = @window.pixel_size
      screen = @terminal.screen
      marks = @config.marks_commands ? Input::CommandMarks.marks(screen) : []
      notes = @config.marks_commands ? Input::CommandMarks.notes(screen) : []
      Gpu::View.new(width:, height:, padding:, selection: @input.selection&.visible_ranges || [],
                    cursor: !bar_cursor && (@blink || !@terminal.cursor_blink? || !@focused), focused: @focused,
                    blink: @blink, time: (now * 1000).to_i, preedit: @input.preedit, marks:,
                    labels: notes + @input.labels, highlights: @input.highlights(@changes),
                    bar: @input.dialog&.bar, list: @input.list, status: @status_bar.text,
                    progress: (@terminal.progress if @progress_end))
    end

    # The column where the user writes in the bar, or nil.
    def bar_cursor = @input.dialog&.bar&.last

    def place_input_method
      scale = self.scale
      column = @terminal.screen.x
      row = @terminal.screen.y
      if bar_cursor
        column = [bar_cursor, @terminal.cols - 1].min
        row = @terminal.rows - 1
      end
      x = padding + (column * @fonts.cell_width)
      y = padding + (row * @fonts.cell_height)
      area = [x, y, @fonts.cell_width, @fonts.cell_height].map { |pixels| (pixels / scale).round }
      return if area == @text_area

      @window.text_area = @text_area = area
    end

    # -- Time --------------------------------------------------------------

    def blinking?
      @renderer.blinking? || (@focused && !bar_cursor && @terminal.cursor_visible? && @terminal.cursor_blink?)
    end

    def update_progress
      return unless @progress_end && now >= @progress_end

      @progress_end = nil
      @dirty = true
    end

    def update_blink
      @dirty = true if @next_picture && now >= @next_picture
      before = @blinking
      @blinking = blinking?
      return if !@blinking || (before && now < @next_blink)

      # Something that begins to blink is visible first.
      @blink = !before || !@blink
      @next_blink = now + BLINK_INTERVAL
      @dirty = true
    end

    # The cursor stays visible while the user types.
    def show_cursor
      @blink = true
      @next_blink = now + BLINK_INTERVAL
      yield
    end

    # A program that uses the full screen, such as the editor of the configuration,
    # hides the text until it ends.
    def show_error(message)
      @alerts.show("obentou", message) if @terminal.alternate?
      @terminal.display("\r\n\e[31mobentou: #{message.scrub.gsub(/[[:cntrl:]]+/, " ")}\e[0m\r\n")
      redraw
    end
  end
end
