# frozen_string_literal: true

require "test_helper"
require "stringio"

# Runs the whole application in a hidden window.
module AppHelpers
  private

  def run_app(*command, load_config: nil, **, &configure)
    config = Obentou::Config.new
    config.shell(*command)
    config.window(columns: 40, rows: 10, padding: 0)
    configure&.call(config)
    config.every(20, &:quit) # Never hang.
    @app = Obentou::App.new(config, hidden: true, **, &load_config)
    @app.run
  rescue Obentou::Native::MissingLibrary, Obentou::Error => e
    raise if ENV["OBENTOU_REQUIRE_DISPLAY"] || !e.message.match?(/SDL|cannot load/)

    omit(e.message)
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  def window = @app.instance_variable_get(:@window)

  def select_first_cell
    @app.selection = Obentou::Input::Selection.new(@app.terminal.screen, 0, 0)
  end

  # The window has the size of the block, in pixels, on the same display.
  def fix_window(&)
    scale = window.scale
    window.define_singleton_method(:scale) { scale }
    window.define_singleton_method(:pixel_size, &)
  end

  def record_resizes(resizes)
    @app.instance_variable_get(:@session).define_singleton_method(:resize) do |cols, rows, pixels:|
      resizes << [cols, rows, pixels]
      super(cols, rows, pixels:)
    end
  end

  # What SDL reports, byte for byte.
  def key_event(character, modifiers: 0)
    [Obentou::Window::KEY_DOWN, character.ord, modifiers].pack("L@20lS").ljust(Obentou::Window::EVENT_SIZE, "\0")
  end

  def text_event(text)
    [Obentou::Window::TEXT_INPUT, text].pack("L@12a*").ljust(Obentou::Window::EVENT_SIZE, "\0")
  end

  # The window returns these events together, and those of the next call in
  # another round. SDL_PushEvent is no way to do this: sdl2-compat, which
  # Homebrew has instead of SDL2, crashes when it gets text.
  def deliver(*events)
    unless @batches
      @batches = batches = []
      window.define_singleton_method(:wait_events) { |timeout| batches.shift || super(timeout) }
    end
    @batches << events.filter_map { |event| window.send(:translate, event) }
  end

  # Looks again and again, but not forever. A reload drops the timer of run_app.
  def quit_when(terminal, &done)
    terminal.after(10, &:quit)
    look = proc { done.call ? terminal.quit : terminal.after(0.05, &look) }
    terminal.after(0, &look)
  end

  # Remembers for every frame if an update was going on, and the first line.
  def record_frames(frames)
    @app.instance_variable_get(:@renderer).define_singleton_method(:draw) do |terminal, view|
      frames << [terminal.synchronized?, terminal.screen.lines.first.text.strip]
      super(terminal, view)
    end
  end

  # Runs one round of the main loop as if the program wrote +chunk+ at +time+.
  # The clock of the application stands still in between.
  def output_at(time, chunk)
    control_time_and_output unless @output
    @time = @start + time
    @output << chunk.b
    @app.send(:step)
  end

  def control_time_and_output
    @start = now + 1
    @output = output = []
    time = -> { @time }
    @app.define_singleton_method(:now) { time.call }
    window.define_singleton_method(:wait_events) { |_| [] }
    @app.instance_variable_get(:@session).define_singleton_method(:take) { output.shift }
  end

  # Some systems have a substitute for every font that does not exist.
  def without_font(name)
    collection = Obentou::Font::Collection
    collection.define_singleton_method(:new) do |family: nil, **options|
      raise Obentou::Font::NotFound, "font not found: #{name}" if family == name

      super(family:, **options)
    end
    yield
  ensure
    collection.singleton_class.remove_method(:new)
  end

  def with_login_shell(path)
    before = ENV.fetch("SHELL", nil)
    ENV["SHELL"] = path
    yield
  ensure
    ENV["SHELL"] = before
  end

  def capture_errors
    original = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = original
  end
end

# Types into what is open, and looks at it.
module DialogHelpers
  LEFT_CTRL = 0x40
  ESCAPE = 27

  # What SDL reports for typed text: a key and its text for each character.
  def typed(text) = text.each_char.flat_map { |char| [key_event(char), text_event(char)] }

  # Nothing of these tests touches the clipboard of the user.
  def use_clipboard(text = "")
    copied = []
    window.define_singleton_method(:clipboard) { text }
    window.define_singleton_method(:clipboard=) { |value| copied << value }
    copied
  end

  def view = @app.send(:view)
  def bar = view.bar&.first.to_s

  # What the button of the window does.
  def end_window
    deliver
    @batches << [[:quit]]
  end

  # Runs the parts one after the other, each when the program is ready for it.
  def script(terminal, *parts)
    terminal.after(10, &:quit)
    look = proc do
      ready, action = parts.first
      if ready.nil? || ready.call
        parts.shift
        action.call
      end
      terminal.after(0.03, &look) if parts.any?
    end
    terminal.after(0.03, &look)
  end
end
