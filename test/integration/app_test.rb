# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# Runs the whole application in a hidden window.
module AppHelpers
  private

  def run_app(*command, load_config: nil, &configure)
    config = Obentou::Config.new
    config.shell(*command)
    config.window(columns: 40, rows: 10, padding: 0)
    configure&.call(config)
    config.every(20, &:quit) # Never hang.
    @app = Obentou::App.new(config, hidden: true, &load_config)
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

  def capture_errors
    original = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = original
  end
end

class AppTest < Test::Unit::TestCase
  include AppHelpers

  LEFT_ALT = 0x100

  test "shows the output of a program and ends with it" do
    text = title = nil
    run_app("/bin/sh", "-c", "printf '\\033]2;lunch\\007hello bento'; sleep 0.3") do |config|
      config.on(:title) { |_, value| title = value }
      config.on(:exit) { |terminal| text = terminal.text }
    end
    assert_equal "lunch", title
    assert_equal "hello bento", text.strip
  end

  test "scripts drive the program" do
    text = nil
    run_app("/bin/cat") do |config|
      config.on(:start) { |terminal| terminal.after(0.2) { terminal.send_text("typed\n") } }
      config.every(0.1) do |terminal|
        next unless terminal.text.scan("typed").size == 2

        text = terminal.text
        terminal.quit
      end
    end
    assert_equal "typed\ntyped", text.strip
  end

  # The keypad and the emoji picker can send text without a key that is known.
  test "text that arrives without a key reaches the program after a key was used" do
    text = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        deliver(key_event("\r"))
        deliver(text_event("56"))
        quit_when(terminal) { (text = terminal.text).include?("56") }
      end
    end
    assert_equal "56", text.strip
  end

  test "saves a screenshot" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "shot.png")
      run_app("/bin/sh", "-c", "printf '\\033[41m\\033[2J'; sleep 0.5") do |config|
        config.on(:start) do |terminal|
          terminal.after(0.3) { terminal.screenshot(path) }
        end
      end
      image = Obentou::Graphics::Png.decode(File.binread(path))
      red = Obentou::Theme.default.ansi[1]
      assert_equal [red >> 16, (red >> 8) & 0xFF, red & 0xFF], image.pixels.byteslice(0, 3).bytes
    end
  end

  data(
    "an error" => proc { raise "oops" }, "a missing library" => proc { require "oops" },
    "something not implemented" => proc { raise NotImplementedError, "oops" },
    "endless recursion" => proc { raise SystemStackError, "oops" }
  )
  test "a hook that fails does not stop the terminal" do |mistake|
    text = nil
    errors = capture_errors do
      run_app("/bin/sh", "-c", "sleep 0.1; echo fine") do |config|
        config.on(:start, &mistake)
        config.on(:exit) { |terminal| text = terminal.text }
      end
    end
    assert_equal "fine", text.strip
    assert_match(/oops/, errors)
  end

  # The terminal that started this one can be closed.
  test "a mistake that nobody can read does not stop the terminal" do
    text = nil
    original = $stderr
    reader, $stderr = IO.pipe
    reader.close
    $stderr.sync = true
    run_app("/bin/sh", "-c", "sleep 0.1; echo fine") do |config|
      config.on(:start) { raise "lunch" }
      config.on(:exit) { |terminal| text = terminal.text }
    end
    assert_equal "fine", text.strip
  ensure
    $stderr = original
  end

  data(
    "another kind" => proc { raise Exception, "oops" }, # rubocop:disable Lint/RaiseException
    "a message that fails" => proc { raise Class.new(StandardError) { def message = raise("oops") } }
  )
  test "an exception of any kind does not stop the terminal" do |mistake|
    text = nil
    errors = capture_errors do
      run_app("/bin/sh", "-c", "sleep 0.1; echo fine") do |config|
        config.on(:start, &mistake)
        config.on(:exit) { |terminal| text = terminal.text }
      end
    end
    assert_equal "fine", text&.strip
    assert_match(/error in a start hook: .*app_test\.rb/m, errors)
  end

  test "the exit hooks run once, also when the user quits" do
    calls = []
    run_app("/bin/cat") do |config|
      config.on(:exit) { |terminal| calls << terminal.text.strip }
      config.on(:start) do |terminal|
        terminal.display("bento")
        window.define_singleton_method(:wait_events) { |_| [[:quit]] }
      end
    end
    run_app("/bin/sh", "-c", "true") { |config| config.on(:exit) { calls << :ended } }
    assert_equal ["bento", :ended], calls
  end

  test "a script can end the program" do
    assert_raise(SystemExit) { run_app("/bin/cat") { |config| config.on(:start) { exit } } }
  end

  test "a program that was killed is not a success" do
    assert_equal 128 + Signal.list.fetch("KILL"), run_app("/bin/sh", "-c", "kill -KILL $$")
    assert_equal(0, run_app("/bin/cat") { |config| config.on(:start, &:quit) })
  end

  test "quits at once while the program still runs" do
    started = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        started = now
        terminal.quit
      end
    end
    assert_operator now - started, :<, 1 # It waited a whole second for the program.
  end

  test "reads the configuration again with the block it was given" do
    sizes = []
    load_config = -> { Obentou::Config.new.tap { |config| config.font nil, size: 21 } }
    run_app("/bin/cat", load_config:) do |config|
      config.on(:start) do |terminal|
        sizes << terminal.font_size
        terminal.reload_config
        sizes << terminal.font_size
        terminal.quit
      end
    end
    assert_equal [14, 21], sizes
  end

  test "the text of a key that reloads the configuration does not reach the program" do
    text = answered = nil
    run_app("/bin/cat") do |config|
      config.bind("alt+r", :reload_config)
      config.on(:start) do |terminal|
        deliver(key_event("r", modifiers: LEFT_ALT), text_event("r"))
        # The program answers this line, and would show an "r" before it.
        deliver(key_event("\r"))
        quit_when(terminal) do
          text = terminal.text
          answered = terminal.cursor == [0, 2]
        end
      end
    end
    assert_equal "", text.strip
    assert_true answered
  end

  test "a configuration with a font that does not exist changes nothing" do
    text = config = nil
    sizes = []
    ticks = 0
    bad = -> { Obentou::Config.new.tap { |changed| changed.font "No Such Font", size: 30 } }
    errors = capture_errors do
      without_font("No Such Font") do
        run_app("/bin/cat", load_config: bad) do |current|
          config = current
          current.every(0.05) { ticks += 1 }
          current.on(:start) do |terminal|
            terminal.reload_config
            sizes << terminal.font_size
            terminal.font_size = 20
            sizes << terminal.font_size
            terminal.font_size = 14
            text = terminal.text
            terminal.after(0.2, &:quit)
          end
        end
      end
    end
    assert_empty errors
    assert_match(/No Such Font/, text)
    assert_equal [14, 20], sizes
    assert_same config, @app.config
    assert_operator ticks, :>, 0
  end

  test "moves the input method when the size of the cells changes" do
    areas = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        window.define_singleton_method(:text_area=) do |area|
          areas << area
          areas.one? ? terminal.after(0) { terminal.font_size = 40 } : terminal.quit
        end
        terminal.after(5, &:quit)
      end
    end
    assert_equal 2, areas.size
    assert_operator areas[1][3], :>, areas[0][3] * 2
  end

  test "sleeps while a program holds a synchronized update" do
    rounds = 0
    run_app("/bin/sh", "-c", "printf '\\033[?2026hx'; sleep 0.4") do |config|
      config.on(:start) do
        window.define_singleton_method(:wait_events) do |timeout|
          rounds += 1
          super(timeout)
        end
      end
    end
    assert_operator rounds, :<, 500 # It was many thousands.
  end

  test "every synchronized update has its own time limit" do
    frames = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        record_frames(frames)
        output_at(0, "\e[?2026hone")
        output_at(0.1, "\e[?2026l\e[?2026h two")
        output_at(0.2, " three") # Too late for the first update, but not for the second.
        output_at(0.22, "\e[?2026l")
        terminal.quit
      end
    end
    assert_equal [[false, "one"], [false, "one two three"]], frames
  end

  test "draws a synchronized update that does not end in time" do
    frames = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        record_frames(frames)
        output_at(0, "\e[?2026hone")
        output_at(0.14, " two")
        output_at(0.16, " three")
        terminal.quit
      end
    end
    assert_equal [[true, "one two three"]], frames
  end
end

# What the cursor and the keys do, which SDL reports together with their text.
class AppInputTest < Test::Unit::TestCase
  include AppHelpers

  test "the cursor is there when it can blink again" do
    cursors = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        output_at(0, "$ ")
        record_cursors(cursors)
        window.define_singleton_method(:wait_events) { |_| [[:focus, false]] }
        output_at(0.1, "x")
        window.define_singleton_method(:wait_events) { |_| [[:focus, true]] }
        output_at(5, "y")
        window.define_singleton_method(:wait_events) { |_| [] }
        output_at(5.1, "\e[?25l")
        output_at(9, "\e[?25h")
        terminal.quit
      end
    end
    assert_equal [true] * 4, cursors
  end

  test "a key that waits for its text is sent without one" do
    text = nil
    run_app("/bin/cat", "-v") do |config|
      config.on(:start) do |terminal|
        press = Obentou::Input::KeyPress.new(key: "q", modifiers: Obentou::Input::KeyPress::ALT, right_alt: true)
        @app.config.option_as_alt(true)
        deliver(key_event("a"), text_event("a"))
        @batches << [[:key, press], [:text, "@"]] << [[:key, press]]
        quit_when(terminal) { (text = terminal.text).include?("q") }
      end
    end
    assert_equal "a@^[q", text.strip
  end

  private

  def record_cursors(cursors)
    @app.instance_variable_get(:@renderer).define_singleton_method(:draw) do |terminal, view|
      cursors << view.cursor
      super(terminal, view)
    end
  end
end

# What happens when the configuration or the size changes.
class AppChangesTest < Test::Unit::TestCase
  include AppHelpers

  test "a reload in a timer ends the other repeating timers that are due" do
    calls = []
    load_config = -> { Obentou::Config.new.tap { |config| config.every(0.01) { calls << :new } } }
    run_app("/bin/cat", load_config:) do |config|
      config.every(0.01) do |terminal|
        calls << :reload
        terminal.reload_config
      end
      config.every(0.01) { calls << :old }
      config.on(:start) do |terminal|
        terminal.after(0.01) { calls << :once }
        terminal.after(0.3, &:quit)
        sleep 0.05 # Now all of them are due, but not the one that quits.
      end
    end
    assert_equal [0, 1, 1], [calls.count(:old), calls.count(:reload), calls.count(:once)]
    assert_include calls, :new
  end

  data("without an end" => Float::INFINITY, "without a number" => Float::NAN)
  test "a timer that never comes is a mistake, and the terminal goes on" do |seconds|
    text = nil
    errors = capture_errors do
      run_app("/bin/sh", "-c", "sleep 0.1; echo fine") do |config|
        config.on(:start) { |terminal| terminal.after(seconds) { nil } }
        config.on(:exit) { |terminal| text = terminal.text }
      end
    end
    assert_equal "fine", text.strip
    assert_match(/error in a start hook: .*needs a number of seconds/, errors)
  end

  test "a timer can be too far away for the clock" do
    timeout = nil
    run_app("/bin/cat") do |config|
      config.cursor :block, blink: false
      config.on(:start) do |terminal|
        @app.instance_variable_set(:@timers, [])
        @app.instance_variable_set(:@dirty, false)
        terminal.after(1e308) { nil }
        timeout = @app.send(:timeout)
      ensure
        terminal.quit
      end
    end
    assert_equal 60_000, timeout
  end

  test "a reload applies vsync, unless it fails" do
    applied = []
    bad = true
    load_config = lambda do
      Obentou::Config.new.tap do |config|
        config.performance vsync: true
        config.font "No Such Font" if bad
      end
    end
    without_font("No Such Font") do
      run_app("/bin/cat", load_config:) do |config|
        config.on(:start) do |terminal|
          window.define_singleton_method(:vsync=) { |enabled| applied << enabled }
          terminal.reload_config
          applied << :failed
          bad = false
          terminal.reload_config
          terminal.quit
        end
      end
    end
    assert_equal [:failed, true], applied
  end

  test "timers that are due together run in the order of their time" do
    calls = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        terminal.after(0.03) { calls << :last }
        terminal.after(0.02) { calls << :second }
        terminal.after(0.02) { calls << :third }
        terminal.after(0.01) { calls << :first }
        terminal.after(0.04, &:quit)
        sleep 0.05
      end
    end
    assert_equal %i[first second third last], calls
  end

  test "an error message can have any bytes" do
    text = nil
    errors = capture_errors do
      run_app("/bin/cat", load_config: -> { raise Obentou::Error, "caf\xE9\n弁当" }) do |config|
        config.on(:start) do |terminal|
          terminal.reload_config
          text = terminal.text
          terminal.quit
        end
      end
    end
    assert_empty errors
    assert_equal "obentou: caf\uFFFD 弁当", text.strip
  end

  test "a font that does not exist is reported with its line" do
    text = nil
    load_config = -> { Obentou::Config.new.tap { |config| config.font "No Such Font" } }
    line = __LINE__ - 1
    without_font("No Such Font") do
      run_app("/bin/cat", load_config:) do |config|
        config.on(:start) do |terminal|
          terminal.reload_config
          text = terminal.text
          terminal.quit
        end
      end
    end
    assert_match(/font not found: No Such Font \(.*app_test\.rb:#{line}\)/, text.delete("\n"))
  end

  # A window that is minimized can have no size, and then no scale either.
  data("nothing" => [[0, 0], [0, 0]], "no points" => [nil, [0, 0]], "no pixels" => [[0, 0], [800, 400]])
  test "a window without a size changes nothing" do |(pixels, points)|
    resizes = []
    size = nil
    run_app("/bin/cat") do |config|
      config.on(:resize) { |_, *cells| resizes << cells }
      config.on(:start) do |terminal|
        resizes.clear
        window.define_singleton_method(:pixel_size) { pixels || super() }
        window.define_singleton_method(:size) { points }
        @batches = [[[:resize], [:redraw], [:mouse_move, 5, 5]]]
        deliver
        terminal.after(0.1) do
          size = [terminal.cols, terminal.rows]
          terminal.quit
        end
      end
    end
    assert_equal [[], [40, 10]], [resizes, size]
  end

  # With a scale of 1.25, 801 points are 1001 pixels.
  test "keeps the fonts when only rounding changes the scale" do
    loaded = []
    count = 0
    scale = 1.25
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        app = @app
        window.define_singleton_method(:scale) { scale }
        app.send(:fit_grid)
        app.define_singleton_method(:open_fonts) { |*arguments| super(*arguments).tap { count += 1 } }
        [1001.fdiv(801), 2.5].each do |changed|
          scale = changed
          app.send(:fit_grid)
          loaded << count
        end
        terminal.quit
      end
    end
    assert_equal [0, 1], loaded
  end

  test "an error message does not mix with a sequence of the program" do
    text = nil
    run_app("/bin/cat", load_config: -> { raise Obentou::Error, "oops" }) do |config|
      config.on(:start) do |terminal|
        @app.terminal.feed("\e[3")
        terminal.reload_config
        @app.terminal.feed("1mX")
        text = terminal.text
        terminal.quit
      end
    end
    assert_equal "obentou: oops\nX", text.strip
  end

  test "tells the program the new size in pixels when only the cells change" do
    resizes = []
    hooks = 0
    cell = kept = nil
    run_app("/bin/cat") do |config|
      config.on(:resize) { hooks += 1 }
      config.on(:start) do |terminal|
        hooks = 0
        app = @app
        fix_window { app.send(:grid_size, 40, 10) }
        record_resizes(resizes)
        select_first_cell
        terminal.font_size = 28
        cell = [@app.terminal.cell_width, @app.terminal.cell_height]
        @app.send(:fit_grid)
        kept = !@app.selection.nil?
        terminal.quit
      end
    end
    assert_equal [[40, 10, [40 * cell[0], 10 * cell[1]]]], resizes
    assert_equal [0, true], [hooks, kept]
  end

  test "a tiny window changes the size only once" do
    resizes = []
    hooks = []
    kept = nil
    run_app("/bin/cat") do |config|
      config.on(:resize) { |_, *size| hooks << size }
      config.on(:start) do |terminal|
        hooks.clear
        fix_window { [1, 1] }
        record_resizes(resizes)
        @app.send(:fit_grid)
        select_first_cell
        2.times { @app.send(:fit_grid) }
        kept = !@app.selection.nil?
        terminal.quit
      end
    end
    assert_equal [[2, 1]], hooks
    assert_equal [1, true], [resizes.size, kept]
  end
end
