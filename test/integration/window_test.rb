# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"

class WindowTest < Test::Unit::TestCase
  LIMIT = 15

  # SDL calls the resize block while it holds a lock of its own. If another
  # thread waits for that lock with Ruby's global lock in hand, both stop
  # forever. A stopped process cannot time out, so this one is a child.
  STRESS = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    resized = 0
    window.on_resize { resized += 1 }
    sender = Thread.new { 20_000.times { window.wake_up } }
    turn = 0
    while sender.alive?
      window.wait_events(1)
      window.resize(100 + ((turn += 1) % 50), 100) if (turn % 10).zero?
    end
    window.close
    puts "finished, resized: #{resized.positive?}"
  RUBY

  test "waking up from another thread never blocks" do
    output, status = run_child(STRESS)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    assert_equal "finished, resized: true", output.strip
  end

  # SDL holds a lock while it calls the watch of the window, also on the thread
  # that wakes it up. If that thread ends in there, nobody unlocks it.
  KILLED = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    300.times do
      sender = Thread.new { loop { window.wake_up } }
      sleep 0.0005
      sender.kill
      window.wait_events(0)
      sender.join
    end
    window.close
    puts "finished"
  RUBY

  test "a thread that is killed while it wakes up the window does not block it" do
    output, status = run_child(KILLED)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    assert_equal "finished", output.strip
  end

  # Prints the interval of SDL after each way to choose it.
  VSYNC = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true, vsync: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    interval = Fiddle::Function.new(Obentou::Native::Sdl::LIBRARY.open["SDL_GL_GetSwapInterval"], [], Fiddle::TYPE_INT)
    results = [interval.call]
    [false, true].each do |enabled|
      window.vsync = enabled
      results << interval.call
    end
    window.close
    puts results.inspect
  RUBY

  test "waits for the screen only while vsync is on" do
    output, status = run_child(VSYNC)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    omit("the driver has no vsync") if output.strip == "[0, 0, 0]"
    assert_equal "[1, 0, 1]", output.strip
  end

  WAITING = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    window.wait_events(0) # What the new window has sent.
    Thread.new { sleep 0.5; Process.kill(:TERM, Process.pid) }
    begin
      window.wait_events(nil) while true
    rescue SignalException => e
      puts e.message
    end
  RUBY

  # Ruby handles a signal on the main thread, which SDL keeps while nothing happens.
  test "a signal ends the program while the window waits for events" do
    output, status = run_child(WAITING)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the signal was ignored"
    assert_equal "SIGTERM", output.strip
  end

  # Reads the event for long unfinished text, with text that belongs to SDL. It
  # cannot go through the queue: sdl2-compat makes this event itself, from real
  # input, and drops one that a program sends, as its number has another meaning in SDL3.
  LONG_PREEDIT = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    library = Obentou::Native::Sdl::LIBRARY.open
    pointer = Fiddle::TYPE_VOIDP
    hint = Fiddle::Function.new(library["SDL_GetHint"], [pointer], pointer).call("SDL_IME_SUPPORT_EXTENDED_TEXT")
    puts hint.null? ? "no hint" : hint.to_s
    copy = Fiddle::Function.new(library["SDL_strdup"], [pointer], pointer).call("x" * 1000)
    event = Obentou::Native::Sdl::Records::LongTextEditingEvent.malloc(Fiddle::RUBY_FREE)
    event.type = 0x305
    event.text = copy
    preedit = window.send(:translate, event.to_ptr[0, event.class.size].ljust(64, "\0"))
    window.close
    puts preedit == [:preedit, "x" * 1000]
  RUBY

  test "asks SDL for unfinished text of any length" do
    output, status = run_child(LONG_PREEDIT)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    assert_equal %w[1 true], output.split
  end

  # The class of a window, by which desktops group windows and find their icon,
  # is the name of the program: without a hint, that is "ruby".
  WINDOW_CLASS = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    pointer = Fiddle::TYPE_VOIDP
    hint = Fiddle::Function.new(Obentou::Native::Sdl::LIBRARY.open["SDL_GetHint"], [pointer], pointer)
    %w[SDL_VIDEO_X11_WMCLASS SDL_VIDEO_WAYLAND_WMCLASS].each do |name|
      value = hint.call(name)
      puts value.null? ? "none" : value.to_s
    end
    window.close
  RUBY

  test "gives its windows the name of the program on X11 and Wayland" do
    output, status = run_child(WINDOW_CLASS)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    assert_equal %w[obentou obentou], output.split
  end

  # Defines play, which sends a real event of AppKit, that stays in this process,
  # for "a" or the key with another code. The input method is replaced by one that types
  # "a" and counts how often it is asked: the real one offers accents as soon as
  # it hears of a repeated key. Prints that count and what the window reports,
  # for each of the events.
  KEYS = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    pointer = Fiddle::TYPE_VOIDP
    void = Fiddle::TYPE_VOID
    long = Fiddle::TYPE_LONG
    double = Fiddle::TYPE_DOUBLE
    runtime = Fiddle.dlopen("/usr/lib/libobjc.A.dylib")
    find_class, selector = %w[objc_getClass sel_registerName].map do |name|
      Fiddle::Function.new(runtime[name], [pointer], pointer)
    end
    message = lambda do |receiver, name, types = [], *arguments, result: pointer|
      function = Fiddle::Function.new(runtime["objc_msgSend"], [pointer, pointer, *types], result)
      function.call(receiver, selector.call(name), *arguments)
    end
    view = find_class.call("SDLTranslatorResponder")
    if view.null?
      puts "no SDL 2"
      exit
    end
    letter = message.call(find_class.call("NSString"), "stringWithUTF8String:", [pointer], "a")
    message.call(letter, "retain")
    asked = 0
    input_method = Fiddle::Closure::BlockCaller.new(void, [pointer] * 3) do |receiver, *|
      asked += 1
      nowhere = [(2**63) - 1, 0]
      message.call(receiver, "insertText:replacementRange:", [pointer, long, long], letter, *nowhere, result: void)
    end
    Fiddle::Function.new(runtime["class_replaceMethod"], [pointer] * 4, pointer)
                    .call(view, selector.call("interpretKeyEvents:"), input_method, "v@:@")

    application = message.call(find_class.call("NSApplication"), "sharedApplication")
    create = "keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:" \
             "charactersIgnoringModifiers:isARepeat:keyCode:"
    types = [long, double, double, long, double, long, pointer, pointer, pointer, Fiddle::TYPE_CHAR, Fiddle::TYPE_SHORT]
    window.wait_events(0) # What the new window has sent.
    down = 10
    up = 11
    play = lambda do |type, repeat, flags = 0, code = 0|
      event = message.call(find_class.call("NSEvent"), create, types, type, 0.0, 0.0, flags, 0.0, 0, nil, letter,
                           letter, repeat, code)
      message.call(application, "postEvent:atStart:", [pointer, Fiddle::TYPE_CHAR], event, 0, result: void)
      events = []
      20.times do
        events.concat(window.wait_events(50).select { |name, *| %i[key text].include?(name) })
        break if events.any?
      end
      puts [asked, *events.map { |name, value, action| name == :key ? "#{action} #{value.key}" : value }].join(" ")
    end
  RUBY

  HELD_KEY = <<~RUBY
    [[down, 0], [down, 1], [down, 1], [up, 0], [down, 0], [up, 0]].each { |event| play.call(*event) }
    window.close
  RUBY

  # Option is the left one, alone and then with "a", which is typed without it at the end.
  OPTION = <<~RUBY
    window.option_composes = false
    changed = 12
    option = 0x80020
    [[changed, 0, option, 58], [down, 0, option], [down, 1, option], [up, 0, option], [changed, 0, 0, 58],
     [down, 0], [down, 1], [up, 0]].each { |event| play.call(*event) }
    window.close
  RUBY

  test "macOS types a held letter again without asking the input method, which would offer accents" do
    assert_equal ["1 press a a", "1 repeat a a", "1 repeat a a", "1 release a", "2 press a a", "2 release a"],
                 play_keys(HELD_KEY)
  end

  test "macOS does not ask the input method about keys with Option, which would begin an accent" do
    assert_equal ["0 press left_alt", "0 press a", "0 repeat a", "0 release a", "0 release left_alt", "1 press a a",
                  "1 repeat a a", "1 release a"], play_keys(OPTION)
  end

  # Prints the geometry of a window, of a second one that got it, of one that was
  # put far away, and of one in full screen, which is only pretended.
  GEOMETRY = <<~'RUBY'
    require "obentou"
    sdl = Obentou::Native::Sdl
    place = Obentou::Window::Geometry.new(x: 120, y: 130, width: 300, height: 200, fullscreen: false)
    show = ->(geometry) { puts geometry.to_h.values.join(" ") }
    open = lambda do |geometry, &block|
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
      window.geometry = geometry
      window.wait_events(50)
      block&.call(window)
      window.geometry.tap { window.close }
    end
    begin
      show.call(first = open.call(place))
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    show.call(open.call(first))
    show.call(open.call(place.with(x: 10**12, y: -(10**12))))
    show.call(open.call(place) do |window|
      flags = 0
      sdl.define_singleton_method(:get_window_flags) { |_| flags }
      sdl.define_singleton_method(:set_window_fullscreen) { |_, mode| flags = mode }
      window.toggle_fullscreen
      window.resize(640, 480)
    end)
  RUBY

  # Systems can move a window a little, such as below a menu.
  test "a second window takes the place of the first, and none gets lost" do
    output, status = run_child(GEOMETRY)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    first, second, far, fullscreen = output.lines(chomp: true).map(&:split)
    [first, second, fullscreen].each { |geometry| assert_place [120, 130, 300, 200], geometry }
    assert_equal %w[false false false true], [first, second, far, fullscreen].map(&:last)
    x, y, *size = far.first(4).map(&:to_i)
    assert_equal [300, 200], size
    assert_true x.between?(0, 10_000) && y.between?(0, 10_000), "still far away: #{x}, #{y}"
  end

  # Prints how far below the top of the display a window from above it is put, on
  # each system, when SDL does not know the borders.
  TITLE_BAR = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    sdl = Obentou::Native::Sdl
    sdl.define_singleton_method(:get_window_borders_size) { |*| -1 }
    sdl.define_singleton_method(:get_num_video_displays) { 1 }
    sdl.define_singleton_method(:get_display_usable_bounds) { |_, bounds| bounds.replace([0, 25, 1000, 700].pack("l4")) && 0 }
    sdl.define_singleton_method(:set_window_position) { |_, *position| puts position.inspect }
    %i[macos linux].each do |system|
      Obentou::Platform.define_singleton_method(:current) { system }
      window.geometry = Obentou::Window::Geometry.new(x: 10, y: 0, width: 300, height: 200, fullscreen: false)
    end
    window.close
  RUBY

  test "leaves room for the title bar on macOS, where SDL does not know it" do
    output, status = run_child(TITLE_BAR)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    assert_equal ["[10, 53]", "[10, 25]"], output.lines(chomp: true)
  end

  private

  def assert_place(expected, geometry)
    tolerance = Obentou::Platform.macos? ? 40 : 0
    expected.zip(geometry.map(&:to_i)) { |value, actual| assert_in_delta value, actual, tolerance, geometry.inspect }
  end

  # Returns the lines that the events of the source have printed.
  def play_keys(source)
    omit("only macOS has this input method") unless Obentou::Platform.macos?
    output, status = run_child(KEYS + source)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    omit("sdl2-compat is in the place of SDL 2, and SDL 3 handles keys differently") if output.start_with?("no SDL 2")
    assert_not_nil status, "the window froze"
    output.lines(chomp: true)
  end

  # Returns the output and the status, which is nil when the child had to be killed.
  def run_child(source)
    library = File.expand_path("../../lib", __dir__)
    Open3.popen2e(RbConfig.ruby, "-I", library, "-e", source) do |input, output, process|
      input.close
      finished = process.join(LIMIT)
      Process.kill(:KILL, process.pid) unless finished
      [output.read, finished && process.value]
    end
  end
end
