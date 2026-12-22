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

  # An SDL_KeyboardEvent.
  def key(symbol, modifiers, scancode)
    event = [Obentou::Window::KEY_DOWN, 0, 1, 1, 0, scancode, symbol, modifiers].pack("L3CCx2llS")
    Translator.new.translate(event.ljust(Obentou::Window::EVENT_SIZE, "\0"))
  end

  test "shortcuts work on a keyboard without Latin letters" do
    left_ctrl = 0x40
    assert_equal [:key, Obentou::Input::KeyPress.parse("ctrl+c")], key("с".ord, left_ctrl, 6)
    assert_equal [:key, Obentou::Input::KeyPress.new(key: "с", modifiers: 0)], key("с".ord, 0, 6)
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

  test "reads unfinished text of older versions of SDL" do
    event = [0x302, 0, 1, "にほ"].pack("L3a32").ljust(Obentou::Window::EVENT_SIZE, "\0")
    assert_equal [:preedit, "にほ"], Translator.new.translate(event)
  end
end
