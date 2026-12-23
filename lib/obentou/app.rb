# frozen_string_literal: true

require_relative "app/sizes"

module Obentou
  # A terminal in a window: connects the program, the emulator, the renderer
  # and the user. Everything here runs on the main thread.
  class App
    include Sizes

    # How long output is processed before the window gets a turn.
    OUTPUT_BUDGET = 0.006
    BLINK_INTERVAL = 0.53
    # A program that forgets to end a synchronized update must not freeze us.
    SYNCHRONIZED_LIMIT = 0.15
    SYNCHRONIZED_END = "\e[?2026l".b.freeze
    # A program that was stopped cannot say that its work does not go on.
    PROGRESS_LIMIT = 15
    # Seconds between two looks at the files of the configuration.
    WATCH_INTERVAL = 0.5

    Timer = Struct.new(:time, :interval, :block)

    attr_reader :config, :terminal, :api, :font_size

    # The block returns the configuration again when it is reloaded. Without
    # it, +config_path+ is read. That file, which can be written later, is
    # watched with those that it requires: a change reloads the configuration.
    # A +problem+ is a message to show at the start. With +command_required+, the
    # login shell does not stand in for a command that cannot run.
    def initialize(config, config_path: nil, hidden: false, problem: nil, command_required: false, &load_config)
      @config = config
      @load_config = load_config || -> { Config.load(config_path) }
      @watch = ConfigWatch.new(config_path) { Config.files } if config_path
      @hidden = hidden
      @problems = [*problem]
      @command_required = command_required
      @api = Api.new(self)
      @timers = []
      @font_size = config.font_size
      @focused = true
      @blink = true
      @blinking = true
      @dirty = true
      @changes = 0
      @next_frame = @next_blink = 0
    end

    # Returns the exit status of the program.
    def run
      open_window
      start_session
      @problems.each { |message| show_error(message) }
      start_timers
      run_hooks(:start)
      step until @done
      run_hooks(:exit)
      @session.exit_status || 0
    rescue Interrupt
      130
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
    def clipboard = @window.clipboard
    def toggle_fullscreen = @window.toggle_fullscreen
    def binding_for(press) = @config.binding_for(press)
    def binding?(press) = !binding_for(press).nil?
    def search = @input.search
    def hints = @input.hints
    def ask(kind, question, &) = @input.ask(kind, question, &)
    def notify(title, body) = @alerts.show(title, body)
    def show_theme(theme) = @themes.show(theme)

    def selection=(selection)
      @input.selection = selection
    end

    def clipboard=(text)
      @window.clipboard = text
    end

    def font_size=(size)
      return if size == @font_size

      use_fonts(open_fonts(@config, size))
      @font_size = size
      fit_grid
    end

    def after(seconds, &block)
      @timers << Timer.new(now + seconds, nil, block)
    end

    def capture = @renderer.capture(@terminal, view)

    def run_binding(press)
      action = binding_for(press)
      guard("binding") do
        case action
        when :quit then request_quit
        when Symbol then @api.public_send(action)
        else action.call(@api)
        end
      end
      redraw
    end

    # A mistake in a script must not take the terminal down.
    def guard(what)
      yield
    rescue SystemExit, SignalException
      raise
    rescue Exception => e # rubocop:disable Lint/RescueException
      Api.report "error in a #{what}: #{describe(e)}"
    end

    # Everything that can fail comes first: a mistake changes nothing.
    def reload_config
      config = @watch ? @watch.reading(&@load_config) : @load_config.call
      fonts = open_fonts(config, config.font_size)
      @config = config
      @font_size = config.font_size
      apply_config
      use_fonts(fonts)
      fit_grid
      @window.vsync = config.vsync
      start_timers
    rescue Error => e
      show_error(e.message)
    end

    private

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # -- Start and end -----------------------------------------------------

    def open_window
      @window = Window.new(width: 800, height: 500, title: "obentou", hidden: @hidden, vsync: @config.vsync)
      @renderer = Gpu::Renderer.new
      @terminal = Terminal.new(cols: @config.columns, rows: @config.rows, history_limit: @config.history_limit)
      @alerts = Alerts.new(self)
      @themes = ThemeSwitch.new(@terminal) { redraw }
      Graphics::Decoder.fallback = Native::SdlImage.method(:decode) if Native::SdlImage.load
      apply_config
      use_fonts(open_first_fonts)
      width, height = grid_size(@config.columns, @config.rows).map { |pixels| (pixels / scale).ceil }
      @window.resize(width, height)
      fit_grid
      @window.on_resize { resize_while_dragging }
    end

    def apply_config
      @themes.use(@config)
      @terminal.history_limit = @config.history_limit
      @terminal.set_default_cursor(@config.cursor_shape, blink: @config.cursor_blink)
      @input ||= Input::Controller.new(self)
      redraw
    end

    def start_session
      @session = open_session(@config.command)
      @terminal.on_reply { |bytes| @session.write(bytes) }
      @terminal.on_event { |name, *arguments| terminal_event(name, *arguments) }
    end

    def start_timers
      @timers.reject!(&:interval)
      @config.timers.each { |seconds, block| @timers << Timer.new(now + seconds, seconds, block) }
      @timers << Timer.new(now + WATCH_INTERVAL, WATCH_INTERVAL, ->(_) { reload_config if @watch.changed? }) if @watch
    end

    def close
      @session&.close
      @themes&.close
      @fonts&.close
      @window&.close
    end

    # -- Main loop ---------------------------------------------------------

    def step
      handle_events(@window.wait_events(timeout))
      @themes.poll
      read_output
      @input.step
      run_timers
      update_blink
      update_progress
      limit_synchronized_update
      draw if @dirty && now >= frame_time
      quit if @session.closed? && !@session.output?
    end

    # Milliseconds until something has to happen, or nil.
    def timeout
      return 0 if @session.output? || @input.dialog&.waiting?

      times = @timers.map(&:time)
      times << @next_blink if blinking?
      times << @progress_end
      times << (@dirty ? frame_time : @next_picture)
      times.compact.min&.then { |time| ((time - now) * 1000).clamp(0, 60_000).ceil }
    end

    def handle_events(events)
      # The menu of macOS also reports the key that quits as an end of the window.
      events -= [[:quit]] if events.any? { |event| quits?(event) }
      @input.start_batch
      events.each { |event| handle_event(event) }
      @input.end_batch
    end

    def quits?((name, press, action)) = name == :key && action != :release && binding_for(press) == :quit

    def handle_event(event)
      case event
      in [:key, press, :release] then @input.key(press, :release)
      in [:key, press, action] then show_cursor { @input.key(press, action) }
      in [:text, text] then show_cursor { @input.text(text) }
      in [:preedit, text] then @input.preedit = text
      in [:mouse_down, button, x, y, clicks] then @input.mouse_down(button, *to_grid(x, y), clicks, @window.modifiers)
      in [:mouse_up, button, x, y, _] then @input.mouse_up(button, *to_grid(x, y), @window.modifiers)
      in [:mouse_move, x, y] then @input.mouse_move(*to_grid(x, y), @window.modifiers)
      in [:wheel, steps] then @input.wheel(steps, @window.modifiers)
      in [:drop, path] then drop(path)
      in [:resize] then fit_grid
      in [:redraw] then redraw
      in [:focus, focused] then change_focus(focused)
      in [:quit] then request_quit
      end
    end

    def drop(path) = @input.dialog ? @input.dialog.paste(path) : @api.paste_path(path)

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
      redraw
    end

    def read_output
      deadline = now + OUTPUT_BUDGET
      while (chunk = @session.take)
        feed(chunk)
        run_hooks(:output, chunk) if @config.hooks.key?(:output)
        redraw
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
      when :title then @window.title = arguments.first
      when :clipboard then return self.clipboard = arguments.first
      when :notification then @alerts.program(*arguments)
      when :command_finished then @alerts.command_finished(*arguments)
      when :progress then @progress_end = (now + PROGRESS_LIMIT if arguments.first)
      end
      run_hooks(name, *arguments)
    end

    # -- Drawing -----------------------------------------------------------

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
                    bar: @input.dialog&.bar, progress: (@terminal.progress if @progress_end))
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

    def run_timers
      return if @timers.empty?

      time = now
      due, @timers = @timers.partition { |timer| timer.time <= time }
      config = @config
      due.sort_by.with_index { |timer, index| [timer.time, index] }.each do |timer|
        # The one before it can have loaded another configuration.
        next if timer.interval && !@config.equal?(config)

        @timers << Timer.new(time + timer.interval, timer.interval, timer.block) if timer.interval
        guard("timer") { timer.block.call(@api) }
      end
    end

    # -- Scripts -----------------------------------------------------------

    def run_hooks(name, *arguments)
      return unless @config.hooks.key?(name)

      @config.hooks[name].each { |hook| guard("#{name} hook") { hook.call(@api, *arguments) } }
    end

    # The message of an exception is code of the script too.
    def describe(error)
      error.full_message(highlight: false)
    rescue StandardError
      "#{error.class} at #{error.backtrace&.first}"
    end

    def show_error(message)
      @terminal.display("\r\n\e[31mobentou: #{message.scrub.gsub(/[[:cntrl:]]+/, " ")}\e[0m\r\n")
      redraw
    end
  end
end
