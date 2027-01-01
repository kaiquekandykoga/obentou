# frozen_string_literal: true

require "app_helpers"
require "tmpdir"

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

  # As vim does, which puts back the title that was there before.
  test "a window without a title has the name of the terminal" do
    shown = []
    titles = []
    run_app("/bin/cat") do |config|
      config.on(:title) { |terminal, title| titles << [title, terminal.title] }
      config.on(:start) do |terminal|
        window.define_singleton_method(:title=) { |title| shown << title }
        output_at(0, "\e[22;0t\e]2;vim\a")
        output_at(1, "\e[23;0t")
        output_at(2, "\e]2;lunch\a")
        output_at(3, "\e]2;\a")
      ensure
        terminal.quit
      end
    end
    assert_equal %w[vim obentou lunch obentou], shown
    assert_equal [%w[vim vim], ["", ""], %w[lunch lunch], ["", ""]], titles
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
      run_app("/bin/sh", "-c", "printf '\\033[?25l\\033[41m\\033[2J'; sleep 0.5") do |config|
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

  # Another setting was saved, or another font: the user still wants to read it.
  test "a reload keeps the size that the user chose until the configuration has another one" do
    sizes = []
    fonts = [{}, { line_height: 1.5 }, { size: 21 }, { size: 21 }]
    load_config = -> { Obentou::Config.new.tap { |config| config.font(nil, **fonts.shift) } }
    run_app("/bin/cat", load_config:) do |config|
      config.on(:start) do |terminal|
        look = -> { sizes << [terminal.font_size, @app.terminal.cell_height] }
        look.call
        terminal.font_size = 18
        look.call
        3.times do
          terminal.reload_config
          look.call
        end
        terminal.font_size = 30
        terminal.reload_config
        terminal.reset_font_size
        look.call
        terminal.quit
      end
    end
    assert_equal [14, 18, 18, 18, 21, 21], sizes.map(&:first)
    heights = sizes.map(&:last)
    assert_equal heights[1], heights[2]
    assert_in_delta heights[2] * 1.5, heights[3], 2
    assert_equal heights[4], heights[5]
  end

  test "a reload keeps the theme that a script chose" do
    backgrounds = []
    run_app("/bin/cat", load_config: -> { Obentou::Config.new }) do |config|
      config.on(:start) do |terminal|
        terminal.theme = :gruvbox
        terminal.reload_config
        backgrounds << @app.terminal.palette.background
        terminal.quit
      end
    end
    assert_equal [Obentou::Theme.fetch(:gruvbox).background], backgrounds
  end

  test "a wheel that goes sideways reaches the program" do
    sent = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        window.define_singleton_method(:modifiers) { 0 }
        @app.define_singleton_method(:send_bytes) { |bytes| sent << bytes }
        output_at(0, "\e[?1000h\e[?1006h")
        [[:wheel, 1.0], [:wheel, 0.0, 1.0]].each { |event| @app.send(:handle_event, event) }
      ensure
        terminal.quit
      end
    end
    assert_equal ["\e[<64;1;1M", "\e[<67;1;1M"], sent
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

  # SDL forgets the place together with the focus.
  test "tells the input method its place again when the focus comes back" do
    areas = []
    counts = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        window.define_singleton_method(:text_area=) { |area| areas << area }
        [[], [], [[:focus, false]], [[:focus, true]], []].each do |events|
          @app.send(:handle_events, events)
          @app.send(:draw)
          counts << areas.size
        end
      ensure
        terminal.quit
      end
    end
    assert_equal [1, 1, 1, 2, 2], counts
    assert_equal 1, areas.uniq.size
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

  test "reads the shortcuts of the system at the start and with the focus, but not for keys" do
    looks = []
    sent = []
    shortcuts = [[[32, 49, 0xC0000]], [[32, 49, 0xC0000]], []] # Ctrl+Option+Space, until the user turns it off.
    with_system_shortcuts(-> { shortcuts[(looks << :look).size - 1] || [] }) do
      run_app("/bin/cat") do |config|
        config.option_as_alt(false)
        config.on(:start) do |terminal|
          @app.define_singleton_method(:send_bytes) { |bytes| sent << bytes }
          switch = [:key, Obentou::Input::KeyPress.parse("ctrl+alt+space"), :press]
          [[switch], [[:focus, false]], [[:focus, true]], [switch], [[:focus, true]], [switch]].each do |events|
            @app.send(:handle_events, events)
            sent << looks.size
          end
        ensure
          terminal.quit
        end
      end
    end
    assert_equal [1, 1, 2, 2, 3, "\0", 3], sent
  end

  test "the cursor is there at the start" do
    cursors = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        record_cursors(cursors)
        [0, 0.4, 0.6].each { |time| output_at(time, "x") }
        terminal.quit
      end
    end
    assert_equal [true, true, false], cursors
  end

  test "a key that waits for its text is sent without one" do
    text = nil
    run_app("/bin/cat", "-v") do |config|
      config.on(:start) do |terminal|
        press = Obentou::Input::KeyPress.new(key: "q", modifiers: Obentou::Input::KeyPress::ALT, right_alt: true)
        @app.config.option_as_alt(true)
        deliver(key_event("a"), text_event("a"))
        @batches << [[:key, press, :press], [:text, "@"]] << [[:key, press, :press]]
        quit_when(terminal) { (text = terminal.text).include?("q") }
      end
    end
    assert_equal "a@^[q", text.strip
  end

  private

  def with_system_shortcuts(source)
    shortcuts = Obentou::Input::SystemShortcuts
    original = shortcuts.method(:system_source)
    shortcuts.define_singleton_method(:system_source) { source }
    yield
  ensure
    shortcuts.define_singleton_method(:system_source, original) if original
  end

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

  test "Option composes characters unless it is Alt, also after a reload" do
    seen = []
    window_class = Obentou::Window
    window_class.define_singleton_method(:new) do |**options|
      super(**options).tap { |window| window.define_singleton_method(:option_composes=) { |value| seen << value } }
    end
    changed = Obentou::Config.new.tap { |config| config.option_as_alt(false) }
    run_app("/bin/cat", load_config: -> { changed }) do |config|
      config.option_as_alt(true)
      config.on(:start) do |terminal|
        terminal.reload_config
        terminal.quit
      end
    end
    assert_equal [false, true], seen
  ensure
    window_class.singleton_class.remove_method(:new)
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

  test "starts with the font of the system when that of the configuration does not exist" do
    text = line = nil
    sizes = []
    without_font("No Such Font") do
      run_app("/bin/cat") do |config|
        config.font "No Such Font", size: 20, line_height: 1.5, ligatures: false
        line = __LINE__ - 1
        config.bind("ctrl+g", :clear)
        config.on(:start) do |terminal|
          text = terminal.text
          sizes << terminal.font_size
          terminal.font_size = 30
          sizes << terminal.font_size
          terminal.quit
        end
      end
    end
    assert_match(/\A\s*obentou: font not found: No Such Font \(.*app_test\.rb:#{line}\)\s*\z/, text.delete("\n"))
    assert_equal [20, 30], sizes
    config = @app.config
    assert_equal [nil, nil, 20, 1.5, false],
                 [config.font_family, config.font_place, config.font_size, config.line_height, config.ligatures]
    assert_equal :clear, config.binding_for(Obentou::Input::KeyPress.parse("ctrl+g"))
  end

  test "does not start without any font" do
    collection = Obentou::Font::Collection
    collection.define_singleton_method(:new) { |**| raise Obentou::Font::NotFound, "font not found: any" }
    error = assert_raise(Obentou::Font::NotFound) { run_app("/bin/cat") }
    assert_equal "font not found: any", error.message
    assert_raise(Obentou::Font::NotFound) { run_app("/bin/cat") { |config| config.font "No Such Font" } }
  ensure
    collection.singleton_class.remove_method(:new)
  end

  test "starts the login shell when the program of the configuration cannot run" do
    at_start = nil
    answered = false
    with_login_shell("/bin/sh") do
      run_app("/nope/shell") do |config|
        config.on(:start) do |terminal|
          at_start = terminal.text
          terminal.send_text("echo \"$0 $((40 + 2))\"\n")
          quit_when(terminal) { answered = terminal.text.include?("-sh 42") }
        end
      end
    end
    assert_match(%r{\A\s*obentou: cannot run /nope/shell: No such file}, at_start.delete("\n"))
    assert_true answered
  end

  test "does not start when a program that is required cannot run" do
    error = assert_raise(Obentou::Error) { run_app("/nope/shell", command_required: true) }
    assert_match(%r{\Acannot run /nope/shell: }, error.message)
  end

  test "does not start when the login shell cannot run either" do
    session = Obentou::Session
    login_shell = session.method(:login_shell)
    session.define_singleton_method(:login_shell) { [["/nope/login", "-login"]] }
    error = assert_raise(Obentou::Error) { run_app("/nope/shell") }
    assert_match(%r{\Acannot run /nope/login: }, error.message)
  ensure
    session.define_singleton_method(:login_shell, login_shell)
  end

  test "shows every problem of the start before the output of the program" do
    at_start = text = nil
    without_font("No Such Font") do
      with_login_shell("/bin/sh") do
        run_app("/nope/shell", problem: "config.rb:3: a mistake") do |config|
          config.window(columns: 200, rows: 20)
          config.env("HOME" => "/nope") # The startup files of the user can print anything.
          config.font "No Such Font"
          config.on(:start) do |terminal|
            at_start = terminal.text
            terminal.send_text("echo $((40 + 2))\n")
            quit_when(terminal) { (text = terminal.text).match?(/^42$/) }
          end
        end
      end
    end
    problems = at_start.lines.map(&:strip).reject(&:empty?)
    assert_equal 3, problems.size
    assert_equal "obentou: config.rb:3: a mistake", problems[0]
    assert_match(/\Aobentou: font not found: No Such Font \(.*\)\z/, problems[1])
    assert_match(%r{\Aobentou: cannot run /nope/shell: }, problems[2])
    assert_true text.start_with?(at_start.rstrip)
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

# What the user sees of a mistake in the configuration.
class AppErrorMessageTest < Test::Unit::TestCase
  include AppHelpers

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

  # The message is on the primary screen, which a program like vim or tmux hides.
  data("hidden by a full screen program" => ["\e[?1049h", [["obentou", "line 3: no"]]], "visible" => ["", []])
  test "an error message is also a notification when it is" do |(output, expected)|
    shown = []
    texts = []
    run_app("/bin/cat", load_config: -> { raise Obentou::Error, "line 3: no" }) do |config|
      config.on(:start) do |terminal|
        notifier = Object.new
        notifier.define_singleton_method(:notify) { |*arguments| shown << arguments }
        @app.instance_variable_set(:@alerts, Obentou::Alerts.new(@app, notifier:))
        @app.terminal.feed(output)
        terminal.reload_config
        texts << terminal.text.strip
        @app.terminal.feed("\e[?1049l")
        texts << terminal.text.strip
      ensure
        terminal.quit
      end
    end
    assert_equal expected, shown
    message = "obentou: line 3: no"
    assert_equal [output.empty? ? message : "", message], texts
  end
end

# What lies over the terminal and takes the keyboard.
class AppDialogsTest < Test::Unit::TestCase
  include AppHelpers
  include DialogHelpers

  test "searches the history, and the program gets none of the keys" do
    seen = {}
    run_app("/bin/sh", "-c", "echo bento; seq 1 40; printf 'ready '; exec cat -v") do |config|
      config.bind("ctrl+f", :search)
      config.on(:start) do |terminal|
        script(
          terminal,
          [-> { terminal.text.include?("ready") }, lambda {
            deliver(key_event("f", modifiers: LEFT_CTRL))
            deliver(*typed("bento"))
          }],
          [-> { view.highlights.any? }, lambda {
            seen.update(bar:, highlights: view.highlights, text: terminal.text.lines.first.strip, cursor: view.cursor)
            deliver(key_event(ESCAPE), text_event("\e"))
            deliver(*typed("x"))
          }],
          [-> { terminal.text.include?("ready x") }, lambda {
            seen.update(after: terminal.text.lines.last.strip, closed: view.bar.nil?)
            terminal.quit
          }]
        )
      end
    end
    assert_equal({ bar: "Find: bento", highlights: [[0, 0, 5, :current]], text: "bento", cursor: false,
                   after: "ready x", closed: true }, seen)
  end

  test "a search through a long history keeps the program going" do
    seen = nil
    run_app("/bin/sh", "-c", "seq 1 60000; printf 'ready '; exec cat") do |config|
      config.scrollback 100_000
      config.on(:start) do |terminal|
        script(terminal,
               [-> { terminal.text.include?("ready") }, lambda {
                 terminal.search
                 deliver(*typed("bento"))
                 terminal.after(0.05) { terminal.send_text("lunch\n") }
               }],
               [-> { terminal.text.scan("lunch").size == 2 && bar.include?("no match") }, lambda {
                 seen = true
                 terminal.quit
               }])
      end
    end
    assert_true seen
  end

  test "a label copies its text" do
    copied = labels = left = nil
    run_app("/bin/sh", "-c", "printf 'lib/a.rb:12 ready'; exec cat") do |config|
      config.bind("ctrl+o", :hints)
      config.on(:start) do |terminal|
        copied = use_clipboard
        script(terminal,
               [-> { terminal.text.include?("ready") }, -> { deliver(key_event("o", modifiers: LEFT_CTRL)) }],
               [-> { view.labels.any? }, lambda {
                 labels = view.labels
                 deliver(*typed("a"))
               }],
               [-> { copied.any? }, lambda {
                 left = [view.labels, terminal.text.strip]
                 terminal.quit
               }])
      end
    end
    assert_equal [[0, 0, "a", :hint]], labels
    assert_equal ["lib/a.rb:12"], copied
    assert_equal [[], "lib/a.rb:12 ready"], left
  end

  test "a file that is dropped is in the open bar with the next frame" do
    bars = []
    before = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        terminal.choose(%w[apple], title: "Fruits") { flunk }
        output_at(0, "")
        @app.instance_variable_get(:@renderer).define_singleton_method(:draw) { |_, view| bars << view.bar&.first }
        @time = @start + 1
        @app.send(:step)
        before = bars.dup
        @app.send(:handle_event, [:drop, "/tmp/lunch"])
        @app.send(:step)
      ensure
        terminal.quit
      end
    end
    assert_empty before
    assert_match(%r{\AFruits: /tmp/lunch\b}, bars.first.to_s)
  end

  test "asks before it pastes lines" do
    question = before = text = nil
    run_app("/bin/cat") do |config|
      config.bind("ctrl+v", :paste)
      config.on(:start) do |terminal|
        use_clipboard("one\ntwo\n")
        script(terminal,
               [nil, -> { deliver(key_event("v", modifiers: LEFT_CTRL)) }],
               [-> { view.bar }, lambda {
                 question = bar
                 before = terminal.text.strip
                 deliver(key_event("\r"))
               }],
               [-> { terminal.text.scan("two").size == 2 }, lambda {
                 text = terminal.text
                 terminal.quit
               }])
      end
    end
    assert_equal "Paste 2 lines? They may run at once.  return: paste   escape: cancel", question
    assert_equal ["", "one\ntwo\none\ntwo"], [before, text.strip]
  end

  test "asks before it quits while a shell runs a program" do
    questions = []
    status = run_app("/bin/sh", "-i") do |config|
      config.env("PS1" => "ready> ", "ENV" => nil)
      config.bind("ctrl+q", :quit)
      config.on(:start) do |terminal|
        session = @app.instance_variable_get(:@session)
        script(terminal,
               [-> { terminal.text.include?("ready>") }, -> { terminal.send_text("sleep 20\n") }],
               [-> { session.busy? }, -> { end_window }],
               [-> { view.bar }, lambda {
                 questions << bar
                 deliver(key_event(ESCAPE))
               }],
               # As on a Mac, where the menu reports the key too.
               [-> { view.bar.nil? }, lambda {
                 deliver(key_event("q", modifiers: LEFT_CTRL))
                 @batches.last << [:quit]
               }],
               [-> { view.bar }, lambda {
                 questions << bar
                 end_window
               }])
      end
    end
    assert_equal ["A program is still running.  return: quit   escape: cancel"] * 2, questions
    assert_equal 0, status
  end

  test "ends when the program ends while it asks" do
    asked = nil
    run_app("/bin/sh", "-c", "sleep 0.3") do |config|
      config.on(:start) { @app.ask(:quit, "Sure?") { flunk } }
      config.on(:exit) { asked = view.bar }
    end
    assert_equal ["Sure?", nil], asked
  end

  test "goes to the prompts that a program marks, and shows how commands ended" do
    seen = {}
    commands = "for i in 1 2 3; do " \
               "printf '\\033]133;A\\007$ \\033]133;B\\007run %s\\n\\033]133;C\\007' $i; seq 1 12; " \
               "printf '\\033]133;D;%s\\007' $((i - 1)); done; printf 'ready '; exec cat"
    run_app("/bin/sh", "-c", commands) do |config|
      config.bind("ctrl+p", :previous_prompt)
      config.on(:start) do |terminal|
        script(terminal,
               [-> { terminal.text.include?("ready") }, -> { deliver(*[key_event("p", modifiers: LEFT_CTRL)] * 2) }],
               [-> { terminal.text.start_with?("$ run 2") }, lambda {
                 seen.update(marks: view.marks, labels: view.labels)
                 @app.config.command_marks false
                 seen.update(without: [view.marks, view.labels])
                 terminal.quit
               }])
      end
    end
    assert_equal({ marks: [[0, :failed]], labels: [[0, 34, "exit 1", :note]], without: [[], []] }, seen)
  end

  test "the input method is where the user writes in the bar" do
    area = cell = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        window.define_singleton_method(:scale) { 1.0 }
        window.define_singleton_method(:text_area=) { |value| area = value }
        terminal.search
        @app.send(:draw)
        cell = [@app.terminal.cell_width, @app.terminal.cell_height]
        terminal.quit
      end
    end
    assert_equal [6 * cell[0], 9 * cell[1], *cell], area
  end

  # Shows the bytes that it gets.
  RAW = "stty raw -echo; printf 'ready '; exec cat -v"

  test "unfinished text of the input method goes with the focus, and the keys work again" do
    preedits = []
    text = nil
    run_app("/bin/sh", "-c", RAW) do |config|
      config.on(:start) do |terminal|
        script(terminal,
               [-> { terminal.text.include?("ready") }, lambda {
                 deliver
                 @batches << [[:preedit, "あ"]]
               }],
               [-> { view.preedit }, lambda {
                 preedits << view.preedit
                 @batches << [[:focus, false]] << [[:focus, true]]
               }],
               [-> { @batches.empty? }, lambda {
                 preedits << view.preedit
                 deliver(key_event("\e"), key_event("\r"))
                 deliver(*typed("x"))
               }],
               [-> { terminal.text.include?("x") }, lambda {
                 text = terminal.text.strip
                 terminal.quit
               }])
      end
    end
    assert_equal "ready ^[^Mx", text
    assert_equal ["あ", nil], preedits
  end

  data("together" => [[[:focus, false], [:preedit, ""], [:text, "あ"]]],
       "later" => [[[:focus, false]], [[:preedit, ""], [:text, "あ"]]],
       "with the key that ends it" => [[[:key, Obentou::Input::KeyPress.parse("return"), :press],
                                        [:focus, false], [:preedit, ""], [:text, "あ"]]])
  test "text that the input method finishes when the focus is lost arrives once" do |batches|
    sent = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        @app.define_singleton_method(:send_bytes) { |bytes| sent << bytes }
        [[[:preedit, "あ"]], *batches].each { |events| @app.send(:handle_events, events) }
      ensure
        terminal.quit
      end
    end
    assert_equal "あ", sent.join.dup.force_encoding("UTF-8")
  end
end

# A list to pick from: of scripts, and the command palette.
class AppListsTest < Test::Unit::TestCase
  include AppHelpers
  include DialogHelpers

  # A shell that marks what it runs, one command after the other.
  SHELL = "n=0; printf 'ready '; while read -r line; do " \
          "printf '\\033]133;A\\007$ \\033]133;B\\007%s\\n\\033]133;C\\007' \"$line\"; echo out; " \
          "printf '\\033]133;D;%s\\007ready ' $n; n=$((n + 1)); done"

  test "a script gets the item that the user picks, and the program none of the keys" do
    chosen = nil
    seen = {}
    run_app("/bin/sh", "-c", "printf 'ready '; exec cat") do |config|
      config.on(:start) do |terminal|
        script(terminal,
               [-> { terminal.text.include?("ready") }, lambda {
                 terminal.choose([:apple, :banana, 5], title: "Fruits") { |item| chosen = item }
                 deliver(*typed("5"))
               }],
               [-> { view.list.size == 1 }, lambda {
                 seen.update(list: view.list, bar: view.bar)
                 deliver(key_event("\r"))
                 deliver(*typed("x"))
               }],
               [-> { terminal.text.include?("ready x") }, lambda {
                 seen.update(text: terminal.text.strip, after: [view.list, view.bar])
                 terminal.quit
               }])
      end
    end
    assert_equal 5, chosen
    assert_equal({ list: [["5", nil, :chosen]], bar: ["Fruits: 5   1 of 3", 9], text: "ready x", after: [[], nil] },
                 seen)
  end

  test "a mistake in a choice does not stop the terminal" do
    text = nil
    errors = capture_errors do
      run_app("/bin/cat") do |config|
        config.on(:start) do |terminal|
          terminal.choose([1]) { raise "oops" }
          deliver(key_event("\r"))
          deliver(*typed("fine"))
          quit_when(terminal) { (text = terminal.text).include?("fine") }
        end
      end
    end
    assert_equal "fine", text.strip
    assert_match(/error in a choice: .*oops/, errors)
  end

  test "the palette runs an action as its key does" do
    question = nil
    sizes = []
    run_app("/bin/sh", "-i") do |config|
      config.env("PS1" => "ready> ", "ENV" => nil)
      config.bind("ctrl+p", :command_palette)
      config.on(:start) do |terminal|
        session = @app.instance_variable_get(:@session)
        script(terminal,
               [-> { terminal.text.include?("ready>") }, -> { terminal.send_text("sleep 20\n") }],
               [-> { session.busy? }, lambda {
                 sizes << terminal.font_size
                 deliver(key_event("p", modifiers: LEFT_CTRL))
                 deliver(*typed("increase font"))
                 deliver(key_event("\r"))
               }],
               [-> { terminal.font_size == 15 }, lambda {
                 terminal.command_palette
                 deliver(*typed("quit"))
                 deliver(key_event("\r"))
               }],
               [-> { bar.include?("still running") }, lambda {
                 question = bar
                 deliver(key_event("\r"))
               }])
      end
    end
    assert_equal [14], sizes
    assert_equal "A program is still running.  return: quit   escape: cancel", question
  end

  test "the palette runs the commands of scripts, and reports their mistakes" do
    ran = []
    errors = capture_errors do
      run_app("/bin/cat") do |config|
        config.command("Open dashboard") do |terminal|
          ran << terminal
          raise "oops"
        end
        config.on(:start) do |terminal|
          terminal.command_palette
          deliver(*typed("dash"))
          deliver(key_event("\r"))
          quit_when(terminal) { ran.any? }
        end
      end
    end
    assert_equal [@app.api], ran
    assert_match(/error in a command: .*oops/, errors)
  end

  test "the palette puts what was run before at the prompt, and does not run it" do
    before = after = nil
    run_app("/bin/sh", "-c", SHELL) do |config|
      config.on(:start) do |terminal|
        script(terminal,
               [-> { terminal.text.include?("ready") }, -> { terminal.send_text("lunch time\n") }],
               [-> { terminal.last_command&.exit_status }, lambda {
                 terminal.command_palette
                 deliver(*typed("lunch"))
                 deliver(key_event("\r"))
               }],
               [-> { terminal.text.strip.end_with?("ready lunch time") }, lambda {
                 before = terminal.commands.size
                 terminal.send_text("\n")
               }],
               [-> { terminal.commands.size == 2 }, lambda {
                 after = terminal.commands.map(&:text)
                 terminal.quit
               }])
      end
    end
    assert_equal [1, ["lunch time"] * 2], [before, after]
  end

  # A shell on another computer tells its directory too, through ssh.
  test "takes the directory of this computer only" do
    seen = []
    run_app("/bin/cat") do |config|
      config.on(:cwd) { |terminal, _| seen << terminal.cwd }
      config.on(:start) do |terminal|
        names = ["", "no-such-computer-of-obentou", Etc.uname[:nodename]]
        names.each_with_index { |name, index| output_at(index, "\e]7;file://#{name}/lunch#{index}\a") }
        terminal.quit
      end
    end
    assert_equal %w[/lunch0 /lunch2], seen
  end

  test "hooks get the commands that start and end" do
    seen = []
    alerts = []
    run_app("/bin/sh", "-c", SHELL) do |config|
      config.on(:command_started) { |_, command| seen << [:started, command.running?, command.text] }
      config.on(:command_finished) do |terminal, command|
        seen << [:finished, command.exit_status, command.output.strip]
        seen << (command == terminal.last_command)
      end
      config.on(:start) do |terminal|
        @app.instance_variable_get(:@alerts).define_singleton_method(:command_finished) { |command| alerts << command }
        script(terminal,
               [-> { terminal.text.include?("ready") }, -> { terminal.send_text("lunch\nnap\n") }],
               [-> { seen.size == 6 }, -> { terminal.quit }])
      end
    end
    assert_equal [[:started, true, "lunch"], [:finished, 0, "out"], true, [:started, true, "nap"],
                  [:finished, 1, "out"], true], seen
    assert_equal [Obentou::Command] * 2, alerts.map(&:class)
  end

  test "the rows are not built again for the frames of an open list" do
    built = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        terminal.display("bento")
        @app.send(:draw)
        before = caches
        terminal.command_palette
        @app.send(:draw)
        built = caches.zip(before).count { |cache, old| !cache.equal?(old) }
        terminal.quit
      end
    end
    assert_equal 0, built
  end

  private

  def caches = @app.terminal.screen.lines.map(&:cache)
end

# What a program sets in the window and in the clipboard, which take long.
class AppProgramRequestsTest < Test::Unit::TestCase
  include AppHelpers
  include DialogHelpers

  # Runs the block with a title and a clipboard that only write down what happens.
  def record(*command, **hooks, &block)
    log = []
    run_app(*command) do |config|
      hooks.each { |name, hook| config.on(name) { |terminal, *arguments| hook.call(terminal, *arguments) } }
      config.on(:start) do |terminal|
        window.define_singleton_method(:title=) { |title| log << [:title, title] }
        window.define_singleton_method(:clipboard=) { |text| log << [:write, text] }
        window.define_singleton_method(:clipboard) { "".tap { log << [:read] } }
        block&.call(terminal, log)
      end
    end
    log
  end

  def play(*chunks, **)
    record("/bin/cat", **) do |terminal|
      chunks.each_with_index { |chunk, second| output_at(second, chunk) }
    ensure
      terminal.quit
    end
  end

  def copy_sequence(text) = "\e]52;c;#{[text].pack("m0")}\a"

  test "the window gets the last title of a round, and scripts get all of them" do
    seen = []
    log = play("\e]2;a\a\e]2;b\a\e]2;c\a", title: ->(terminal, title) { seen << [title, terminal.title] })
    assert_equal [%w[a a], %w[b b], %w[c c]], seen
    assert_equal [[:title, "c"]], log
  end

  test "the window does not get the title that it has" do
    log = play("\e]2;obentou\a", "\e]2;a\a", "\e]2;b\a\e]2;a\a", "\e]2;\a", "\e]2;b\a\e]2;\a")
    assert_equal [[:title, "a"], [:title, "obentou"]], log
  end

  test "the window gets a title in the round in which a script shows it" do
    log = record("/bin/cat") do |terminal, titles|
      terminal.after(0) { terminal.display("\e]2;timer\a") }
      output_at(0, "")
      assert_equal [[:title, "timer"]], titles
    ensure
      terminal.quit
    end
    assert_equal 1, log.size
  end

  test "what a program sets at its end arrives" do
    log = record("/bin/sh", "-c", "printf '#{copy_sequence("bento")}\\033]2;last\\007'")
    assert_equal [[:title, "last"], [:write, "bento"]], log.sort
  end

  test "the clipboard gets the last text of a round" do
    log = play("#{copy_sequence("a")}#{copy_sequence("b")}", "", copy_sequence("c"))
    assert_equal [[:write, "b"], [:write, "c"]], log
  end

  test "a script finds the text of the program in the clipboard" do
    log = play("#{copy_sequence("a")}\a#{copy_sequence("b")}", bell: lambda(&:paste))
    assert_equal [[:write, "a"], [:read], [:write, "b"]], log
  end

  test "a text that a script copies later replaces the one of the program" do
    log = play("#{copy_sequence("a")}\a", bell: ->(terminal) { terminal.copy("script") })
    assert_equal [[:write, "script"]], log
  end

  test "the clipboard gets what an exit hook shows" do
    log = play("", exit: ->(terminal) { terminal.display(copy_sequence("bye")) })
    assert_equal [[:write, "bye"]], log
  end
end

# The row below the terminal that a script fills.
class AppStatusBarTest < Test::Unit::TestCase
  include AppHelpers

  def status = @app.send(:view).status
  def grid = [@app.terminal.cols, @app.terminal.rows]

  # Runs one round of the main loop at a time of the test. After this, the clock
  # stands still: whoever calls it has to quit, whatever happens.
  def round_at(time, output = "", events: [])
    control_time_and_output unless @output
    window.define_singleton_method(:wait_events) { |_| events }
    @time = @start + time
    @output << output.b unless output.empty?
    @app.send(:step)
  end

  test "the program gets all its rows at the start, and one more or less after another configuration" do
    grids = []
    texts = []
    reloads = [Obentou::Config.new, Obentou::Config.new.tap { |config| config.status_bar { "again" } }]
    reloads.each { |config| config.window(padding: 0) }
    run_app("/bin/cat", load_config: -> { reloads.shift }) do |config|
      config.status_bar { "first" }
      config.on(:start) do |terminal|
        size = window.pixel_size
        window.define_singleton_method(:pixel_size) { size }
        3.times do |index|
          grids << grid
          @app.send(:step)
          texts << status
          terminal.reload_config if index < 2
        end
      ensure
        terminal.quit
      end
    end
    assert_equal [[40, 10], [40, 11], [40, 10]], grids
    assert_equal ["first", nil, "again"], texts
  end

  test "a window with room for one row only keeps the terminal" do
    size = nil
    run_app("/bin/cat") do |config|
      config.status_bar { "text" }
      config.on(:start) do |terminal|
        app = @app
        fix_window { [app.terminal.cell_width * 20, app.terminal.cell_height] }
        app.send(:fit_grid)
        app.send(:step)
        app.send(:draw)
        size = grid
      ensure
        terminal.quit
      end
    end
    assert_equal [20, 1], size
  end

  test "the text is one clean line of any value" do
    values = ["a\e[1m\tb\nc", "caf\xE9", :symbol, nil, 5]
    texts = []
    run_app("/bin/cat") do |config|
      config.status_bar { values.first }
      config.on(:start) do |terminal|
        5.times do |second|
          round_at(second * 2)
          texts << status
          values.shift
        end
      ensure
        terminal.quit
      end
    end
    assert_equal ["a [1m b", "caf\uFFFD", "symbol", "", "5"], texts
  end

  test "runs once a second, and draws only another text" do
    runs = 0
    text = "same"
    frames = []
    run_app("/bin/cat") do |config|
      config.cursor :block, blink: false
      config.status_bar do
        runs += 1
        text
      end
      config.on(:start) do |terminal|
        round_at(0)
        runs = 0
        record_frames(frames)
        (1..30).each { |tenth| round_at(tenth / 10.0) }
        frames.clear
        (31..60).each { |tenth| round_at(tenth / 10.0) }
        assert_empty frames
        text = "other"
        (61..75).each { |tenth| round_at(tenth / 10.0) }
      ensure
        terminal.quit
      end
    end
    assert_include 6..8, runs
    assert_equal 1, frames.size
  end

  test "runs soon after something has changed, but not for all output" do
    runs = []
    counts = {}
    run_app("/bin/cat") do |config|
      config.status_bar { |terminal| runs << terminal.title }
      config.on(:start) do |terminal|
        round_at(0)
        time = 0
        {
          nothing: "", text: "x" * 100, title: "\e]2;lunch\a", cwd: "\e]7;file:///tmp\a",
          start: "\e]133;A\a$ \e]133;B\ax\r\n\e]133;C\a", finish: "\e]133;D;0\a", many: "\e]2;a\a\e]2;b\a\e]2;c\a",
          focus: [[:focus, false]], size: -> { terminal.font_size += 20 }, theme: -> { terminal.theme = :gruvbox }
        }.each do |name, change|
          round_at(time += 1.5)
          runs.clear
          change.call if change.is_a?(Proc)
          round_at(time + 0.2, change.is_a?(String) ? change : "", events: change.is_a?(Array) ? change : [])
          counts[name] = runs.size
        end
      ensure
        terminal.quit
      end
    end
    assert_equal({ nothing: 0, text: 0, title: 1, cwd: 1, start: 1, finish: 1, many: 1, focus: 1, size: 1, theme: 1 },
                 counts)
  end

  test "a program that changes its title all the time does not run the block for each" do
    runs = 0
    run_app("/bin/cat") do |config|
      config.status_bar { runs += 1 }
      config.on(:start) do |terminal|
        100.times { |index| round_at(index / 100.0, "\e]2;#{index}\a") }
      ensure
        terminal.quit
      end
    end
    assert_include 5..12, runs
  end

  test "a mistake is reported once, and the last text stays" do
    texts = []
    bad = false
    errors = capture_errors do
      run_app("/bin/cat") do |config|
        config.status_bar { bad ? raise("oops #{bad}") : "fine" }
        config.on(:start) do |terminal|
          [false, 1, 1, false, 1, 2].each_with_index do |mistake, second|
            bad = mistake
            round_at(second * 2)
            texts << status
          end
        ensure
          terminal.quit
        end
      end
    end
    assert_equal ["fine"] * 6, texts
    assert_equal [1, 1], [errors.scan("oops 1").size, errors.scan("oops 2").size]
    assert_match(/error in a status bar: /, errors)
  end

  test "without one, nothing wakes the terminal up" do
    timeouts = []
    run_app("/bin/cat") do |config|
      config.cursor :block, blink: false
      config.on(:start) do |terminal|
        @app.instance_variable_set(:@timers, [])
        @app.instance_variable_set(:@dirty, false)
        timeouts << @app.send(:timeout)
        @app.config.status_bar { "text" }
        @app.send(:apply_config)
        @app.send(:step)
        @app.instance_variable_set(:@dirty, false)
        timeouts << @app.send(:timeout)
      ensure
        terminal.quit
      end
    end
    assert_nil timeouts.first
    assert_include 1..1000, timeouts.last
  end

  test "a click on it is one in the last row" do
    selected = nil
    run_app("/bin/cat") do |config|
      config.status_bar { "text" }
      config.on(:start) do |terminal|
        terminal.display("#{"\r\n" * 9}bento")
        window.define_singleton_method(:scale) { 1.0 }
        y = @app.terminal.cell_height * 10.5
        round_at(0, events: [[:mouse_down, :left, 1, y, 2], [:mouse_up, :left, 1, y, 2]])
        selected = terminal.selection
      ensure
        terminal.quit
      end
    end
    assert_equal "bento", selected
  end
end

# The keys that end the window, and the button that does.
class AppQuitTest < Test::Unit::TestCase
  include AppHelpers

  def quits?(platform, *events)
    current = Obentou::Platform.current
    Obentou::Platform.instance_variable_set(:@current, platform)
    @app.instance_variable_set(:@done, false)
    @app.send(:handle_events, events)
    @app.instance_variable_get(:@done)
  ensure
    Obentou::Platform.instance_variable_set(:@current, current)
  end

  # The menu that SDL makes on a Mac reports them as an end of the window too.
  test "cmd+q and cmd+w do only what they are bound to" do
    results = {}
    closed = 0
    run_app("/bin/cat") do |config|
      config.unbind("cmd+q")
      config.bind("cmd+w") { closed += 1 }
      config.bind("cmd+e", :quit)
      config.on(:start) do
        key = ->(chord, action = :press) { [:key, Obentou::Input::KeyPress.parse(chord), action] }
        results = {
          unbound: quits?(:macos, key["cmd+q"], [:quit]), repeated: quits?(:macos, key["cmd+q", :repeat], [:quit]),
          bound: quits?(:macos, key["cmd+w"], [:quit]), button: quits?(:macos, [:quit]),
          released: quits?(:macos, key["cmd+q", :release], [:quit]), other: quits?(:macos, key["cmd+a"], [:quit]),
          to_quit: quits?(:macos, key["cmd+e"], [:quit]), linux: quits?(:linux, key["cmd+q"], [:quit])
        }
      ensure
        @app.quit
      end
    end
    assert_equal({ unbound: false, repeated: false, bound: false, button: true, released: true, other: true,
                   to_quit: true, linux: true }, results)
    assert_equal 1, closed
  end
end

# What programs can ask for besides text.
class AppProtocolsTest < Test::Unit::TestCase
  include AppHelpers

  KEY_UP = Obentou::Window::KEY_UP

  def key_up(character) = key_event(character).tap { |event| event[0, 4] = [KEY_UP].pack("L") }

  test "a program that asks for all keys gets each of them once" do
    text = nil
    run_app("/bin/sh", "-c", "stty raw -echo; printf '\\033[>31uready '; exec cat -v") do |config|
      config.on(:start) do |terminal|
        terminal.after(0.3) do
          deliver(key_event("a"), text_event("a"))
          deliver(key_up("a"), key_event("\r"), key_up("\r"))
          deliver(text_event("é"))
        end
        quit_when(terminal) { (text = terminal.text.delete("\n")).include?("233u") }
      end
    end
    assert_equal "ready ^[[97;;97u^[[97;1:3u^[[13u^[[13;1:3u^[[0;;233u", text.strip
  end

  test "a key that is held when the focus goes away is released" do
    sent = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        @app.terminal.feed("\e[=11u")
        @app.define_singleton_method(:send_bytes) { |bytes| sent << bytes }
        deliver(key_event("\r"))
        @batches << [[:focus, false]]
        deliver(key_up("\r"))
        terminal.after(0.2, &:quit)
      end
    end
    assert_equal ["\e[13u", "\e[13;1:3u"], sent
  end

  test "reports the size after a change to a program that wants to know" do
    sent = []
    cell = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        app = @app
        app.instance_variable_get(:@session).define_singleton_method(:write) { |bytes| sent << bytes }
        app.terminal.feed("\e[?2048h")
        fix_window { app.send(:grid_size, 30, 8) }
        sent.clear
        2.times { app.send(:fit_grid) }
        cell = [8 * app.terminal.cell_height, 30 * app.terminal.cell_width]
        terminal.quit
      end
    end
    assert_equal ["\e[48;8;30;#{cell.join(";")}t"], sent
  end

  test "a progress that nobody goes on with disappears" do
    shown = []
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        [[0, "\e]9;4;3\a"], [14, "x"], [16, "y"], [17, "\e]9;4;1;40\a"], [18, "\e]9;4;0\a"]].each do |time, output|
          output_at(time, output)
          shown << @app.send(:view).progress
        end
        terminal.quit
      end
    end
    assert_equal [[:indeterminate, nil], [:indeterminate, nil], nil, [:normal, 40], nil], shown
  end

  test "programs and scripts show notifications" do
    shown = []
    hooks = []
    run_app("/bin/sh", "-c", "sleep 0.2; printf '\\033]777;notify;lunch;is ready\\007'; sleep 0.2") do |config|
      config.notifications when: :always
      config.on(:notification) { |_, *arguments| hooks << arguments }
      config.on(:start) do |terminal|
        notifier = Object.new
        notifier.define_singleton_method(:notify) { |*arguments| shown << arguments }
        @app.instance_variable_set(:@alerts, Obentou::Alerts.new(@app, notifier:))
        terminal.notify("hello")
      end
    end
    assert_equal [%w[obentou hello], ["lunch", "is ready"]], shown
    assert_equal [["lunch", "is ready"]], hooks
  end

  test "the theme follows the system while it runs" do
    colors = []
    with_appearance do |changes|
      run_app("/bin/cat") do |config|
        config.theme(light: :light, dark: :gruvbox)
        config.on(:start) do |terminal|
          colors << @app.terminal.palette.background
          changes << :light
          @app.send(:step)
          colors << @app.terminal.palette.background
          terminal.quit
        end
      end
    end
    assert_equal(%i[gruvbox light].map { |name| Obentou::Theme.fetch(name).background }, colors)
  end

  private

  # The system is dark at first, and then what is written into the list.
  def with_appearance
    schemes = [:dark]
    source = Struct.new(:schemes) do
      def look = nil
      def scheme = schemes.last
      def interval = 0
      def close = nil
    end
    appearance = Obentou::Appearance
    original = appearance.method(:system_source)
    appearance.define_singleton_method(:system_source) { source.new(schemes) }
    yield schemes
  ensure
    appearance.define_singleton_method(:system_source, original)
  end
end

# The application reads its configuration again when somebody saves it.
class ConfigReloadTest < Test::Unit::TestCase
  include AppHelpers

  test "a configuration that is saved is read again, and so are the files that it requires" do
    with_config("") do |path|
      part = File.join(File.dirname(path), "keys.rb")
      run_app("/bin/cat", config_path: path) do |config|
        config.on(:start) do |terminal|
          File.write(part, scrollback(7))
          File.write(path, "require_relative 'keys'")
          written = nil
          quit_when(terminal) do
            written ||= history_limit == 7 && File.write(part, scrollback(1234))
            history_limit == 1234
          end
        end
      end
      assert_equal 1234, history_limit
    end
  end

  test "a mistake is shown once and changes nothing, until it is corrected" do
    with_config("") do |path|
      text = config = nil
      run_app("/bin/cat", config_path: path, load_config: -> { load_config(path) }) do |current|
        current.on(:start) do |terminal|
          looks = count_looks
          File.write(path, "raise 'oops'")
          after_looks(terminal, looks, 5) do
            text = terminal.text
            config = @app.config
            File.write(path, scrollback(7))
            quit_when(terminal) { history_limit == 7 }
          end
        end
        config = current
        current.scrollback 5
      end
      assert_equal 1, text.scan("oops").size
      assert_equal 5, config.history_limit
      assert_equal [7, 2], [history_limit, @loads]
    end
  end

  test "a configuration that was read with the key is not read once more" do
    with_config("") do |path|
      run_app("/bin/cat", config_path: path, load_config: -> { load_config(path) }) do |config|
        config.on(:start) do |terminal|
          looks = count_looks
          File.write(path, scrollback(7))
          terminal.reload_config
          after_looks(terminal, looks, 3, &:quit)
        end
      end
      assert_equal [7, 1], [history_limit, @loads]
    end
  end

  test "a look that finds nothing draws nothing" do
    with_config("") do |path|
      frames = []
      before = nil
      run_app("/bin/cat", config_path: path) do |config|
        config.cursor :block, blink: false
        config.on(:start) do |terminal|
          looks = count_looks
          record_frames(frames)
          after_looks(terminal, looks, 1) do
            before = frames.size
            after_looks(terminal, looks, 3, &:quit)
          end
        end
      end
      assert_equal before, frames.size
    end
  end

  test "looks at nothing without a file" do
    intervals = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        intervals = @app.instance_variable_get(:@timers).map(&:interval)
        terminal.quit
      end
    end
    assert_equal [20], intervals # The one of run_app.
  end

  private

  def scrollback(lines) = "Obentou.configure { |config| config.scrollback #{lines} }"
  def history_limit = @app.config.history_limit

  def with_config(text)
    Dir.mktmpdir do |directory|
      path = File.join(directory, "config.rb")
      File.write(path, text)
      yield path
    end
  end

  # Reads the file as the command line does, and counts how often.
  def load_config(path)
    @loads = (@loads || 0) + 1
    Obentou::Config.load(path)
  end

  # An array that gets longer with every look at the files.
  def count_looks
    [].tap do |looks|
      @app.instance_variable_get(:@watch).define_singleton_method(:changed?) { super().tap { |found| looks << found } }
    end
  end

  # Runs the block after so many looks in all, but does not wait forever.
  def after_looks(terminal, looks, count, &done)
    terminal.after(10, &:quit)
    look = proc { looks.size >= count ? done.call(terminal) : terminal.after(0.05, &look) }
    terminal.after(0, &look)
  end
end
