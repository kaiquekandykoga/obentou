# frozen_string_literal: true

require "test_helper"

class WindowEventTest < Test::Unit::TestCase
  # Translates events without a display.
  class Translator < Obentou::Window
    def initialize = nil # rubocop:disable Lint/MissingSuper
    public :translate
  end

  NORMAL = 0
  FLIPPED = 1

  # An SDL_MouseWheelEvent.
  def wheel(steps, precise, direction, right: 0, precise_right: 0.0)
    event = [Obentou::Window::MOUSE_WHEEL, 0, 1, 0, right, steps, direction, precise_right, precise].pack("L4l2Lf2")
    Translator.new.translate(event.ljust(Obentou::Window::EVENT_SIZE, "\0"))
  end

  data("precise" => [1, 0.5, 0.5], "whole steps" => [-2, 0.0, -2.0])
  test "reports the wheel in the direction that the user chose" do |(steps, precise, expected)|
    assert_equal [:wheel, expected], wheel(steps, precise, NORMAL)
    assert_equal [:wheel, expected], wheel(steps, precise, FLIPPED)
  end

  data("only to the right" => [0, 0.0, 1, 0.5, [:wheel, 0.0, 0.5]],
       "only to the left" => [0, 0.0, -1, -0.25, [:wheel, 0.0, -0.25]],
       "less than a step" => [0, 0.0, 0, 0.25, [:wheel, 0.0, 0.25]],
       "both" => [-1, -0.5, 2, 1.5, [:wheel, -0.5, 1.5]],
       "whole steps" => [3, 0.0, -2, 0.0, [:wheel, 3.0, -2.0]])
  test "reports the horizontal wheel" do |(steps, precise, right, precise_right, expected)|
    assert_equal expected, wheel(steps, precise, NORMAL, right:, precise_right:)
    assert_equal expected, wheel(steps, precise, FLIPPED, right:, precise_right:)
  end

  # Runs the block with other functions in the place of those of SDL.
  def with_sdl(functions)
    sdl = Obentou::Native::Sdl
    originals = functions.keys.to_h { |name| [name, (sdl.method(name) if sdl.singleton_methods(false).include?(name))] }
    functions.each { |name, function| sdl.define_singleton_method(name) { |*arguments| function.call(*arguments) } }
    yield
  ensure
    originals.each do |name, original|
      original ? sdl.define_singleton_method(name, original) : sdl.singleton_class.remove_method(name)
    end
  end

  # What SDL answers to a new window. A window without a context is an error.
  def answers(context)
    { load: nil, set_hint: 1, init: 0, gl_set_attribute: 0, load_opengl: nil, gl_unload_library: nil,
      create_window: Fiddle::Pointer.new(1), gl_create_context: context, get_error: +"no context",
      gl_delete_context: nil, destroy_window: nil, quit: nil, gl_set_swap_interval: 0, start_text_input: nil,
      create_system_cursor: Fiddle::NULL, set_cursor: nil, add_event_watch: nil, del_event_watch: nil,
      has_event: 0, event_state: 1 }
  end

  # Runs the block with an SDL that only notes in @calls what it is asked. No
  # library is loaded.
  def with_fake_sdl(context: Fiddle::Pointer.new(1), **functions, &)
    @calls = []
    fakes = answers(context).to_h do |name, result|
      [name, ->(*arguments) { (@calls << [name, *arguments]) && result }]
    end
    with_sdl(fakes.merge(functions), &)
  end

  def called = @calls.map(&:first)

  Geometry = Obentou::Window::Geometry

  # Runs the block with a window at 10, 60 of 400x300 points, on a display of
  # 1000x700 below a menu of 25, with a title bar of 20 and other borders of 1.
  # The functions replace those of this SDL.
  def with_placed_window(flags: 0, **functions)
    place = { position: [10, 60], size: [400, 300], flags: }
    fill = lambda do |values, *buffers|
      buffers.zip(values) { |buffer, value| buffer.replace([value].pack("l")) }
      0
    end
    fakes = {
      get_window_flags: ->(_) { place[:flags] },
      get_window_position: ->(_, *buffers) { fill.call(place[:position], *buffers) },
      get_window_size: ->(_, *buffers) { fill.call(place[:size], *buffers) },
      set_window_position: ->(_, *position) { place[:position] = position },
      set_window_size: ->(_, *size) { place[:size] = size },
      # The window covers the display then.
      set_window_fullscreen: lambda do |_, mode|
        place.update(flags: mode, position: [0, 0], size: [1000, 725])
        0
      end,
      get_num_video_displays: -> { 1 },
      get_display_usable_bounds: ->(_, bounds) { bounds.replace([0, 25, 1000, 700].pack("l4")) && 0 },
      get_window_borders_size: ->(_, *borders) { fill.call([20, 1, 1, 1], *borders) }
    }
    with_fake_sdl(**fakes, **functions) do
      yield Obentou::Window.new(width: 9, height: 9, title: "test"), place
    end
  end

  def geometry(x, y, width, height, fullscreen: false) = Geometry.new(x:, y:, width:, height:, fullscreen:)

  FULLSCREEN = Obentou::Native::Sdl::WINDOW_FULLSCREEN_DESKTOP
  HIDDEN = Obentou::Native::Sdl::WINDOW_HIDDEN

  test "tells where the window is" do
    with_placed_window { |window| assert_equal geometry(10, 60, 400, 300), window.geometry }
  end

  test "a window in full screen remembers where it was before" do
    with_placed_window do |window, place|
      window.toggle_fullscreen
      assert_equal [1000, 725], place[:size]
      assert_equal geometry(10, 60, 400, 300, fullscreen: true), window.geometry
      window.toggle_fullscreen
      assert_equal geometry(0, 0, 1000, 725), window.geometry
    end
  end

  test "a window that the system has put in full screen tells its current place" do
    with_placed_window(flags: FULLSCREEN) do |window|
      assert_equal geometry(10, 60, 400, 300, fullscreen: true), window.geometry
    end
  end

  test "puts the window at a place, with its borders on the display" do
    with_placed_window do |window|
      window.geometry = geometry(50, 80, 500, 200)
      assert_equal geometry(50, 80, 500, 200), window.geometry
      window.geometry = geometry(-10, 0, 3000, 3000)
      assert_equal geometry(1, 45, 998, 679), window.geometry
    end
  end

  test "puts the window in full screen, and remembers the place that it was given" do
    with_placed_window do |window, place|
      2.times do
        window.geometry = geometry(50, 80, 500, 200, fullscreen: true)
        assert_equal FULLSCREEN, place[:flags]
        assert_equal geometry(50, 80, 500, 200, fullscreen: true), window.geometry
      end
    end
  end

  test "leaves full screen for a place without it" do
    with_placed_window(flags: FULLSCREEN) do |window, place|
      window.geometry = geometry(50, 80, 500, 200)
      assert_equal 0, place[:flags]
    end
  end

  test "never puts a hidden window in full screen" do
    with_placed_window(flags: HIDDEN) do |window, place|
      window.geometry = geometry(50, 80, 500, 200, fullscreen: true)
      assert_equal HIDDEN, place[:flags]
      assert_equal geometry(50, 80, 500, 200), window.geometry
    end
  end

  test "places the window without borders when the system does not know them" do
    with_platform(:linux) do
      with_placed_window(get_window_borders_size: ->(*) { -1 }) do |window|
        window.geometry = geometry(-10, 0, 500, 200)
        assert_equal geometry(0, 25, 500, 200), window.geometry
      end
    end
  end

  test "leaves room for the title bar of macOS, which the system does not tell" do
    with_platform(:macos) do
      with_placed_window(get_window_borders_size: ->(*) { -1 }) do |window|
        window.geometry = geometry(-10, 0, 500, 200)
        assert_equal geometry(0, 53, 500, 200), window.geometry
      end
    end
  end

  data("no number of displays" => { get_num_video_displays: -> { -1 } },
       "no bounds" => { get_display_usable_bounds: ->(*) { -1 } })
  test "only changes the size when the system does not know its displays" do |functions|
    with_placed_window(**functions) do |window|
      window.geometry = geometry(5000, 5000, 500, 200)
      assert_equal geometry(10, 60, 500, 200), window.geometry
    end
  end

  def with_platform(name)
    platform = Obentou::Platform
    original = platform.current
    platform.instance_variable_set(:@current, name)
    yield
  ensure
    platform.instance_variable_set(:@current, original)
  end

  # Before 2.0.18, SDL left what is now the precise distance as it was in memory.
  data("without the field" => [[2, 0, 14], 3.0], "with the field" => [[2, 0, 18], 0.5], "newer" => [[2, 32, 0], 0.5])
  test "ignores the precise distance of the wheel in versions of SDL that do not have it" do |(version, expected)|
    with_sdl(version: -> { version }) { assert_equal [:wheel, expected], wheel(3, 0.5, NORMAL) }
  end

  data("without the field" => [[2, 0, 14], [:wheel, 0.0, 2.0], [:wheel, 3.0]],
       "with the field" => [[2, 0, 18], [:wheel, 0.0, 0.5], [:wheel, 3.0, 0.5]])
  test "ignores the precise horizontal distance in versions of SDL that do not have it" do |(version, only, stray)|
    with_sdl(version: -> { version }) do
      assert_equal only, wheel(0, 0.0, NORMAL, right: 2, precise_right: 0.5)
      assert_equal stray, wheel(3, 0.0, NORMAL, precise_right: 0.5)
    end
  end

  data("macOS" => :macos, "other systems" => :linux)
  test "closes the window when it cannot have a context" do |platform|
    with_platform(platform) do
      with_fake_sdl(context: Fiddle::NULL) do
        error = assert_raise(Obentou::Error) { Obentou::Window.new(width: 9, height: 9, title: "test") }
        assert_equal "SDL: no context", error.message
      end
    end
    assert_equal %i[destroy_window gl_unload_library quit], called.last(3)
    assert_not_include called, :gl_delete_context
    assert_not_include called, :del_event_watch
  end

  # Opens a window whose events are those of the block, all in one batch. As in
  # SDL, the watch of the window sees each of them before it is in the queue.
  def events_of(platform, *events)
    queue = []
    take = ->(event, *) { queue.empty? ? 0 : event.replace(queue.shift) && 1 }
    with_platform(platform) do
      with_fake_sdl(wait_event_timeout: take, poll_event: take) do
        window = Obentou::Window.new(width: 9, height: 9, title: "test")
        yield window if block_given?
        watches = @calls.filter_map { |name, watch| watch if name == :add_event_watch }
        events.each do |event|
          watches.each { |watch| watch.call(nil, Fiddle::Pointer[event]) }
          queue << event
        end
        result = window.wait_events(0)
        window.close
        assert_equal(watches, @calls.filter_map { |name, watch| watch if name == :del_event_watch })
        result.map { |name, value, action| name == :key ? [name, value.key, action] : [name, value].compact }
      end
    end
  end

  def held_letter
    [key_event("a".ord, 0, 4), text_event("a"), *[key_event("a".ord, 0, 4, repeat: 1)] * 2,
     key_event("a".ord, 0, 4, type: Obentou::Window::KEY_UP)]
  end

  def text_event(text)
    [Obentou::Window::TEXT_INPUT, 0, 1, text].pack("L3a32").ljust(Obentou::Window::EVENT_SIZE, "\0")
  end

  test "types a held letter again on macOS, after each repeated key" do
    assert_equal [[:key, "a", :press], [:text, "a"], [:key, "a", :repeat], [:text, "a"], [:key, "a", :repeat],
                  [:text, "a"], [:key, "a", :release]], events_of(:macos, *held_letter)
    assert_equal([0, 1], @calls.filter_map { |name, _, state| state if name == :event_state })
  end

  test "leaves held keys to the other systems" do
    assert_equal [[:key, "a", :press], [:text, "a"], [:key, "a", :repeat], [:key, "a", :repeat], [:key, "a", :release]],
                 events_of(:linux, *held_letter)
    assert_not_include called, :event_state
  end

  def option_and_plain_letter
    option = 0x100
    [key_event("e".ord, option, 8), *[key_event("e".ord, option, 8, repeat: 1)] * 2,
     key_event("x".ord, 0, 27), text_event("x"), key_event("x".ord, 0, 27, repeat: 1)]
  end

  # The keys arrive as they are, for the application to encode.
  data("macOS" => [:macos, [0, 1, 0]], "other systems" => [:linux, []])
  test "Option does not compose when the window is told so" do |(platform, states)|
    events = events_of(platform, *option_and_plain_letter) { |window| window.option_composes = false }
    repeated = platform == :macos ? [[:text, "x"]] : []
    assert_equal [[:key, "e", :press], [:key, "e", :repeat], [:key, "e", :repeat], [:key, "x", :press], [:text, "x"],
                  [:key, "x", :repeat], *repeated], events
    assert_equal(states, @calls.filter_map { |name, _, state| state if name == :event_state })
  end

  data("macOS" => :macos, "other systems" => :linux)
  test "tells of a new size while SDL handles the event" do |platform|
    resized = 0
    size, focus = [6, 12].map do |event|
      [Obentou::Window::WINDOW, 0, 1, event].pack("L3C").ljust(Obentou::Window::EVENT_SIZE, "\0")
    end
    assert_equal([[:resize], [:focus, true]],
                 events_of(platform, size, focus) { |window| window.on_resize { resized += 1 } })
    assert_equal 1, resized
  end

  # An SDL_KeyboardEvent.
  def key_event(symbol, modifiers, scancode, type: Obentou::Window::KEY_DOWN, repeat: 0)
    state = type == Obentou::Window::KEY_DOWN ? 1 : 0
    [type, 0, 1, state, repeat, scancode, symbol, modifiers].pack("L3CCx2llS").ljust(Obentou::Window::EVENT_SIZE, "\0")
  end

  def key(...) = Translator.new.translate(key_event(...))

  test "shortcuts work on a keyboard without Latin letters" do
    left_ctrl = 0x40
    assert_equal [:key, Obentou::Input::KeyPress.parse("ctrl+c"), :press], key("с".ord, left_ctrl, 6)
    assert_equal [:key, Obentou::Input::KeyPress.new(key: "с", modifiers: 0), :press], key("с".ord, 0, 6)
  end

  data("press" => [0x300, 0, :press], "repeat" => [0x300, 1, :repeat], "release" => [0x301, 0, :release])
  test "tells what happened to a key" do |(type, repeat, expected)|
    name, press, action = key("a".ord, 0, 4, type:, repeat:)
    assert_equal [:key, "a", expected], [name, press&.key, action]
  end

  # Replaces SDL_free, and returns the addresses that the block frees.
  def freed
    addresses = []
    sdl = Obentou::Native::Sdl
    original = sdl.method(:free) if sdl.respond_to?(:free)
    sdl.define_singleton_method(:free) { |pointer| addresses << pointer.to_i }
    yield
    addresses
  ensure
    original ? sdl.define_singleton_method(:free, original) : sdl.singleton_class.remove_method(:free)
  end

  # An SDL_TextEditingExtEvent. Its pointer is aligned to the size of a pointer.
  def long_preedit(address)
    layout = Fiddle::SIZEOF_VOIDP == 8 ? "L3x4Jl2" : "L3Jl2"
    [0x305, 0, 1, address, 0, 0].pack(layout).ljust(Obentou::Window::EVENT_SIZE, "\0")
  end

  data("long" => ["にほんご" * 20, "にほんご" * 20], "empty" => ["", ""], "broken" => ["a\xFF", "a\uFFFD"])
  test "reads unfinished text of any length and frees it" do |(text, expected)|
    memory = Fiddle::Pointer["#{text}\0"]
    event = nil
    assert_equal([memory.to_i], freed { event = Translator.new.translate(long_preedit(memory.to_i)) })
    assert_equal [:preedit, expected], event
  end

  # An SDL_DropEvent.
  def drop(type, address)
    [type, 0, address].pack("L2J").ljust(Obentou::Window::EVENT_SIZE, "\0")
  end

  test "frees what is dropped on the window, also when it has no use" do
    memory = Fiddle::Pointer["/tmp/a b\0"]
    { 0x1000 => [:drop, "/tmp/a b"], 0x1001 => nil }.each do |type, expected|
      event = :none
      assert_equal([memory.to_i], freed { event = Translator.new.translate(drop(type, memory.to_i)) })
      assert_equal expected, event
    end
    [0x1002, 0x1003].each { |type| assert_empty(freed { assert_nil Translator.new.translate(drop(type, 0)) }) }
  end

  # The text that a method of the window gives to a function of SDL.
  def sent(function, method, text)
    received = nil
    sdl = Obentou::Native::Sdl
    original = sdl.method(function) if sdl.respond_to?(function)
    sdl.define_singleton_method(function) { |*arguments| received = arguments.last }
    Translator.new.public_send(method, text)
    received
  ensure
    original ? sdl.define_singleton_method(function, original) : sdl.singleton_class.remove_method(function)
  end

  data("plain" => ["a\0b", "ab"], "invalid" => ["a\xFFb\0", "a\uFFFDb"], "binary" => ["\xC3\xA9\0".b, "é"],
       "other encoding" => ["é".encode("ISO-8859-1"), "é"])
  test "sends valid text to SDL" do |(text, expected)|
    assert_equal expected.b, sent(:set_clipboard_text, :clipboard=, text).b
    assert_equal expected.b, sent(:set_window_title, :title=, text).b
  end

  test "reads unfinished text of older versions of SDL" do
    event = [0x302, 0, 1, "にほ"].pack("L3a32").ljust(Obentou::Window::EVENT_SIZE, "\0")
    assert_equal [:preedit, "にほ"], Translator.new.translate(event)
  end
end
