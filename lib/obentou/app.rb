# frozen_string_literal: true

module Obentou
  # A terminal in a window: connects the program, the emulator, the renderer
  # and the user. Everything here runs on the main thread.
  class App
    # How long output is processed before the window gets a turn.
    OUTPUT_BUDGET = 0.006
    BLINK_INTERVAL = 0.53
    # A program that forgets to end a synchronized update must not freeze us.
    SYNCHRONIZED_LIMIT = 0.15
    # The size of the window changes its scale by a little, when a point is no
    # whole number of pixels.
    SCALE_ERROR = 0.01
    SYNCHRONIZED_END = "\e[?2026l".b.freeze

    Timer = Struct.new(:time, :interval, :block)

    attr_reader :config, :terminal, :api, :font_size

    # The block returns the configuration again when it is reloaded. Without
    # it, +config_path+ is read.
    def initialize(config, config_path: nil, hidden: false, &load_config)
      @config = config
      @load_config = load_config || -> { Config.load(config_path) }
      @hidden = hidden
      @api = Api.new(self)
      @timers = []
      @font_size = config.font_size
      @focused = true
      @blink = true
      @blinking = true
      @dirty = true
      @next_frame = @next_blink = @drawn_blink = 0
    end

    # Returns the exit status of the program.
    def run
      open_window
      start_session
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

    def redraw = @dirty = true
    def quit = @done = true
    def send_bytes(bytes) = @session&.write(bytes)
    def selection = @input.selection
    def clipboard = @window.clipboard
    def toggle_fullscreen = @window.toggle_fullscreen
    def binding?(press) = !@config.binding_for(press).nil?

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
      action = @config.binding_for(press)
      action.is_a?(Symbol) ? guard("binding") { @api.public_send(action) } : guard("binding") { action.call(@api) }
      redraw
    end

    # Everything that can fail comes first: a mistake changes nothing.
    def reload_config
      config = @load_config.call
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
      Graphics::Decoder.fallback = Native::SdlImage.method(:decode) if Native::SdlImage.load
      apply_config
      use_fonts(open_fonts(@config, @font_size))
      width, height = grid_size(@config.columns, @config.rows).map { |pixels| (pixels / scale).ceil }
      @window.resize(width, height)
      fit_grid
      @window.on_resize { resize_while_dragging }
    end

    def apply_config
      @terminal.palette.apply(@config.color_theme)
      @terminal.history_limit = @config.history_limit
      @terminal.set_default_cursor(@config.cursor_shape, blink: @config.cursor_blink)
      @input ||= Input::Controller.new(self)
      redraw
    end

    def start_session
      @session = Session.new(command: @config.command, cols: @terminal.cols, rows: @terminal.rows,
                             env: @config.environment, pixels: grid_pixels) { @window.wake_up }
      @terminal.on_reply { |bytes| @session.write(bytes) }
      @terminal.on_event { |name, *arguments| terminal_event(name, *arguments) }
    end

    def start_timers
      @timers.reject!(&:interval)
      @config.timers.each { |seconds, block| @timers << Timer.new(now + seconds, seconds, block) }
    end

    def close
      @session&.close
      @fonts&.close
      @window&.close
    end

    # -- Sizes -------------------------------------------------------------

    # Pixels per point. A window without a size, such as a minimized one, has
    # none: it will get the last one back.
    def scale
      scale = @window.scale
      scale.finite? && scale.positive? ? scale : @scale || 1.0
    end

    def open_fonts(config, size)
      Font::Collection.new(size: (size * scale).round, family: config.font_family,
                           line_height: config.line_height, ligatures: config.ligatures)
    rescue Font::NotFound => e
      raise e.class, "#{e.message} (#{config.font_place})" if config.font_place

      raise
    end

    def use_fonts(fonts)
      @fonts&.close
      @fonts = @renderer.fonts = fonts
      @scale = scale
      @terminal.set_cell_size(fonts.cell_width, fonts.cell_height)
      redraw
    end

    def padding = (@config.padding * scale).round
    def grid_pixels = [@terminal.cols * @fonts.cell_width, @terminal.rows * @fonts.cell_height]

    def grid_size(cols, rows)
      [(cols * @fonts.cell_width) + (padding * 2), (rows * @fonts.cell_height) + (padding * 2)]
    end

    # Gives the terminal as many cells as fit in the window.
    def fit_grid
      width, height = @window.pixel_size
      return unless width.positive? && height.positive?

      # The window can move to another display.
      use_fonts(open_fonts(@config, @font_size)) if (scale - @scale).abs > SCALE_ERROR
      cols = (width - (padding * 2)) / @fonts.cell_width
      rows = (height - (padding * 2)) / @fonts.cell_height
      redraw
      before = [@terminal.cols, @terminal.rows]
      @terminal.resize(cols, rows)
      resize_session
      return if before == [@terminal.cols, @terminal.rows]

      @input.selection = nil
      run_hooks(:resize, @terminal.cols, @terminal.rows)
    end

    # Programs that draw images need the size in pixels too, which can change
    # without the grid.
    def resize_session
      size = [@terminal.cols, @terminal.rows, grid_pixels]
      return if size == @session_size

      @session_size = size
      @session&.resize(@terminal.cols, @terminal.rows, pixels: grid_pixels)
    end

    # macOS does not return to the main loop until the mouse is released.
    def resize_while_dragging
      fit_grid
      draw
    end

    # -- Main loop ---------------------------------------------------------

    def step
      events = @window.wait_events(timeout)
      @input.start_batch
      events.each { |event| handle_event(event) }
      @input.end_batch
      read_output
      run_timers
      update_blink
      limit_synchronized_update
      draw if @dirty && now >= frame_time
      quit if @session.closed? && !@session.output?
    end

    # Milliseconds until something has to happen, or nil.
    def timeout
      return 0 if @session.output?

      times = @timers.map(&:time)
      times << @next_blink if blinking?
      times << (@dirty ? frame_time : @next_picture)
      times.compact.min&.then { |time| ((time - now) * 1000).clamp(0, 60_000).ceil }
    end

    def handle_event(event)
      case event
      in [:key, press] then show_cursor { @input.key(press) }
      in [:text, text] then show_cursor { @input.text(text) }
      in [:preedit, text] then @input.preedit = text
      in [:mouse_down, button, x, y, clicks] then @input.mouse_down(button, *to_grid(x, y), clicks, @window.modifiers)
      in [:mouse_up, button, x, y, _] then @input.mouse_up(button, *to_grid(x, y), @window.modifiers)
      in [:mouse_move, x, y] then @input.mouse_move(*to_grid(x, y), @window.modifiers)
      in [:wheel, steps] then @input.wheel(steps, @window.modifiers)
      in [:drop, path] then @api.paste_path(path)
      in [:resize] then fit_grid
      in [:redraw] then redraw
      in [:focus, focused] then change_focus(focused)
      in [:quit] then quit
      end
    end

    def to_grid(x, y)
      scale = self.scale
      [(x * scale) - padding, (y * scale) - padding]
    end

    def change_focus(focused)
      @focused = focused
      @blinking = false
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
      Gpu::View.new(width:, height:, padding:, selection: @input.selection&.visible_ranges || [],
                    cursor: @blink || !@terminal.cursor_blink? || !@focused, focused: @focused, blink: @blink,
                    time: (now * 1000).to_i, preedit: @input.preedit)
    end

    def place_input_method
      scale = self.scale
      x = padding + (@terminal.screen.x * @fonts.cell_width)
      y = padding + (@terminal.screen.y * @fonts.cell_height)
      area = [x, y, @fonts.cell_width, @fonts.cell_height].map { |pixels| (pixels / scale).round }
      return if area == @text_area

      @window.text_area = @text_area = area
    end

    # -- Time --------------------------------------------------------------

    def blinking? = @renderer.blinking? || (@focused && @terminal.cursor_visible? && @terminal.cursor_blink?)

    def update_blink
      redraw if @next_picture && now >= @next_picture
      before = @blinking
      @blinking = blinking?
      return if !@blinking || (before && now < @next_blink)

      # Something that begins to blink is visible first.
      @blink = !before || !@blink
      @next_blink = now + BLINK_INTERVAL
      redraw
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

    # A mistake in a script must not take the terminal down.
    def guard(what)
      yield
    rescue SystemExit, SignalException
      raise
    rescue Exception => e # rubocop:disable Lint/RescueException
      Api.report "error in a #{what}: #{describe(e)}"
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
