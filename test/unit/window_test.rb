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
  def wheel(steps, precise, direction)
    event = [Obentou::Window::MOUSE_WHEEL, 0, 1, 0, 0, steps, direction, 0.0, precise].pack("L4l2Lf2")
    Translator.new.translate(event.ljust(Obentou::Window::EVENT_SIZE, "\0"))
  end

  data("precise" => [1, 0.5, 0.5], "whole steps" => [-2, 0.0, -2.0])
  test "reports the wheel in the direction that the user chose" do |(steps, precise, expected)|
    assert_equal [:wheel, expected], wheel(steps, precise, NORMAL)
    assert_equal [:wheel, expected], wheel(steps, precise, FLIPPED)
  end

  # Runs the block with other functions in the place of those of a module.
  def with_functions(library, functions)
    own = library.singleton_methods(false)
    originals = functions.keys.to_h { |name| [name, (library.method(name) if own.include?(name))] }
    functions.each { |name, function| library.define_singleton_method(name) { |*values| function.call(*values) } }
    yield
  ensure
    originals.each do |name, original|
      original ? library.define_singleton_method(name, original) : library.singleton_class.remove_method(name)
    end
  end

  def with_sdl(functions, &) = with_functions(Obentou::Native::Sdl, functions, &)

  # Tries to open a window that gets no context, and returns the error and the
  # names of the functions that were called. No library is loaded.
  def fail_to_open(macos:)
    calls = []
    note = ->(name, result) { ->(*) { (calls << name) && result } }
    foundation = Obentou::Native::Foundation
    settings = { load: foundation, turn_off: nil }
    functions = { load: nil, set_hint: 1, init: 0, gl_set_attribute: 0, load_opengl: nil, gl_unload_library: nil,
                  create_window: Fiddle::Pointer.new(1), gl_create_context: Fiddle::NULL, get_error: +"no context",
                  gl_delete_context: nil, destroy_window: nil, quit: nil }
    error = with_functions(Obentou::Platform, macos?: -> { macos }) do
      with_functions(foundation, settings.to_h { |name, result| [name, note.call(:"foundation_#{name}", result)] }) do
        with_sdl(functions.to_h { |name, result| [name, note.call(name, result)] }) do
          assert_raise(Obentou::Error) { Obentou::Window.new(width: 9, height: 9, title: "test") }
        end
      end
    end
    [error, calls]
  end

  # Before 2.0.18, SDL left what is now the precise distance as it was in memory.
  data("without the field" => [[2, 0, 14], 3.0], "with the field" => [[2, 0, 18], 0.5], "newer" => [[2, 32, 0], 0.5])
  test "ignores the precise distance of the wheel in versions of SDL that do not have it" do |(version, expected)|
    with_sdl(version: -> { version }) { assert_equal [:wheel, expected], wheel(3, 0.5, NORMAL) }
  end

  test "closes the window when it cannot have a context" do
    error, calls = fail_to_open(macos: false)
    assert_equal "SDL: no context", error.message
    assert_equal %i[destroy_window gl_unload_library quit], calls.last(3)
    assert_not_include calls, :gl_delete_context
  end

  data("macOS" => [true, %i[foundation_load foundation_turn_off init]], "other systems" => [false, %i[init]])
  test "changes the settings of macOS before SDL starts, and nothing elsewhere" do |(macos, expected)|
    _, calls = fail_to_open(macos:)
    assert_equal expected, calls & %i[foundation_load foundation_turn_off init]
  end

  # An SDL_KeyboardEvent.
  def key(symbol, modifiers, scancode, type: Obentou::Window::KEY_DOWN, repeat: 0)
    state = type == Obentou::Window::KEY_DOWN ? 1 : 0
    event = [type, 0, 1, state, repeat, scancode, symbol, modifiers].pack("L3CCx2llS")
    Translator.new.translate(event.ljust(Obentou::Window::EVENT_SIZE, "\0"))
  end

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
