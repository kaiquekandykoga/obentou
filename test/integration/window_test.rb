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

  # Whether macOS shows its menu of accents for a held key, before and after
  # there is a window, and what another argument of the program is then.
  HELD_KEY = <<~'RUBY'
    require "obentou"
    require "fiddle"
    pointer = Fiddle::TYPE_VOIDP
    runtime = Fiddle.dlopen("/usr/lib/libobjc.A.dylib")
    Fiddle.dlopen("/System/Library/Frameworks/Foundation.framework/Foundation")
    find_class, selector = %w[objc_getClass sel_registerName].map do |name|
      Fiddle::Function.new(runtime[name], [pointer], pointer)
    end
    message = lambda do |receiver, name, *arguments, result: pointer|
      function = Fiddle::Function.new(runtime["objc_msgSend"], [pointer] * (2 + arguments.size), result)
      function.call(receiver, selector.call(name), *arguments)
    end
    string = ->(text) { message.call(find_class.call("NSString"), "stringWithUTF8String:", text) }
    settings = message.call(find_class.call("NSUserDefaults"), "standardUserDefaults")
    menu = lambda do
      value = message.call(settings, "boolForKey:", string.call("ApplePressAndHoldEnabled"), result: Fiddle::TYPE_CHAR)
      value.allbits?(1)
    end
    before = menu.call
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    other = message.call(settings, "stringForKey:", string.call("ObentouTest"))
    puts before, menu.call, other.null? ? "lost" : message.call(other, "UTF8String").to_s
    window.close
  RUBY

  # The arguments of a program count more than any setting on the disk, so the
  # result does not depend on those of this computer.
  test "macOS repeats a held key instead of offering accents" do
    omit("only macOS has this menu") unless Obentou::Platform.macos?
    output, status = run_child(HELD_KEY, "-ApplePressAndHoldEnabled", "YES", "-ObentouTest", "kept")
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    assert_equal %w[true false kept], output.split
  end

  private

  # Returns the output and the status, which is nil when the child had to be killed.
  def run_child(source, *arguments)
    library = File.expand_path("../../lib", __dir__)
    Open3.popen2e(RbConfig.ruby, "-I", library, "-e", source, "--", *arguments) do |input, output, process|
      input.close
      finished = process.join(LIMIT)
      Process.kill(:KILL, process.pid) unless finished
      [output.read, finished && process.value]
    end
  end
end
