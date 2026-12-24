# frozen_string_literal: true

require "test_helper"

class HeldKeyTest < Test::Unit::TestCase
  Window = Obentou::Window

  # What SDL does with the text that programs may want.
  class FakeSdl
    attr_reader :wanted, :changes
    attr_accessor :queued

    def initialize
      @wanted = true
      @changes = 0
      @queued = 0
    end

    def has_event(type) = type == Window::TEXT_INPUT ? @queued : 0 # rubocop:disable Naming/PredicatePrefix

    def event_state(type, state)
      raise ArgumentError, "another event: #{type}" unless type == Window::TEXT_INPUT

      @changes += 1
      @wanted = state == 1
    end
  end

  A = 4
  B = 5
  RETURN = 40
  LEFT = 80
  LEFT_SHIFT = 225
  LEFT_OPTION = 226
  # What SDL adds to a key that is pressed meanwhile.
  CTRL_HELD = 0x040
  COMMAND_HELD = 0x400
  OPTION_HELD = 0x100
  RIGHT_OPTION_HELD = 0x200

  setup do
    @sdl = FakeSdl.new
    @held_key = Window::HeldKey.new(@sdl)
  end

  def watch(event) = @held_key.watch(Fiddle::Pointer[event.ljust(Window::EVENT_SIZE, "\0")])

  # An SDL_KeyboardEvent.
  def key(type, scancode, repeat = 0, held: 0)
    watch([type, 0, 1, 1, repeat, scancode, 0, held].pack("L3CCx2l2S"))
  end

  # SDL tells of the key first, and then of its text.
  def press(scancode, text = nil, held: 0)
    key(Window::KEY_DOWN, scancode, held:)
    type(text) if text
  end

  def release(scancode) = key(Window::KEY_UP, scancode)
  def type(text) = watch([Window::TEXT_INPUT, 0, 1, text].pack("L3a32"))
  def compose(text) = watch([Window::TEXT_EDITING, 0, 1, text].pack("L3a32"))

  # An SDL_TextEditingExtEvent.
  def compose_long(text)
    event = Window::Sdl::Records::LongTextEditingEvent.malloc(Fiddle::RUBY_FREE)
    event.type = Window::LONG_TEXT_EDITING
    event.text = text
    watch(event.to_ptr[0, event.class.size])
  end

  # Returns the text that the window has to type for this.
  def repeat(scancode, held: 0)
    key(Window::KEY_DOWN, scancode, 1, held:)
    @held_key.next_text
  end

  # The input method gets the repeated key, and nothing is typed in its place.
  def assert_left_alone(scancode)
    assert_nil repeat(scancode)
    assert_true @sdl.wanted
  end

  test "types the text of a held key again without the input method" do
    press(A, "a")
    assert_true @sdl.wanted
    3.times do
      assert_equal "a", repeat(A)
      assert_false @sdl.wanted
    end
  end

  test "types again after the key is released" do
    press(A, "a")
    repeat(A)
    release(A)
    assert_true @sdl.wanted
    press(B, "é")
    assert_equal "é", repeat(B)
  end

  test "another key takes the place of the held one" do
    press(A, "a")
    repeat(A)
    press(B)
    assert_true @sdl.wanted
    type("b")
    assert_equal "b", repeat(B)
    assert_left_alone(A)
  end

  # Who types fast presses a key before the last one is up.
  test "the release of another key does not end the held one" do
    press(A, "a")
    press(B, "b")
    release(A)
    assert_equal "b", repeat(B)
    release(LEFT_SHIFT)
    assert_true @sdl.wanted
    assert_equal "b", repeat(B)
  end

  test "a modifier does not take the place of the held key" do
    press(A, "a")
    repeat(A)
    press(LEFT_SHIFT)
    assert_true @sdl.wanted
    assert_equal "a", repeat(A)
  end

  data("arrow" => LEFT, "return" => RETURN)
  test "leaves keys without text alone" do |scancode|
    press(scancode)
    assert_left_alone(scancode)
    release(scancode)
    assert_equal 0, @sdl.changes
  end

  test "leaves a key alone whose press it has not seen" do
    type("a")
    assert_left_alone(A)
  end

  data("short" => :compose, "long" => :compose_long)
  test "leaves keys alone while the input method composes" do |compose|
    press(A)
    send(compose, "あ")
    assert_left_alone(A)
    release(A)
    press(B, "b")
    assert_left_alone(B)
  end

  test "does not type again what a key has committed" do
    press(A)
    compose("あ")
    release(A)
    press(RETURN)
    compose("")
    type("あ")
    assert_left_alone(RETURN)
    release(RETURN)
    press(A, "a")
    assert_equal "a", repeat(A)
  end

  test "a key has no text of its own once the input method composes" do
    press(A, "a")
    repeat(A)
    compose("あ")
    compose("")
    assert_left_alone(A)
  end

  test "unfinished text without an address is empty" do
    compose_long(nil)
    press(A, "a")
    assert_equal "a", repeat(A)
  end

  # SDL forgets the text in its queue when nobody wants text any more.
  test "does not lose text that waits in the queue" do
    press(A, "a")
    @sdl.queued = 1
    assert_left_alone(A)
    type("a") # The input method has typed it for the repeated key.
    @sdl.queued = 0
    assert_equal "a", repeat(A)
  end

  test "remembers the text of each repeated key until its event is read" do
    press(A, "a")
    2.times { key(Window::KEY_DOWN, A, 1) }
    release(A)
    press(LEFT)
    key(Window::KEY_DOWN, LEFT, 1)
    press(B, "b")
    key(Window::KEY_DOWN, B, 1)
    assert_equal(["a", "a", nil, "b", nil], Array.new(5) { @held_key.next_text })
  end

  test "puts long text together again" do
    press(A, "a" * 31)
    type("é")
    assert_equal "#{"a" * 31}é", repeat(A)
  end

  test "text of a program is not shared between repeats" do
    press(A, "a")
    repeat(A) << "b"
    assert_equal "a", repeat(A)
  end

  test "Option composes unless it is told not to" do
    press(LEFT_OPTION, held: OPTION_HELD)
    press(A, "å", held: OPTION_HELD)
    assert_true @sdl.wanted
    assert_equal "å", repeat(A, held: OPTION_HELD)
  end

  data("left" => OPTION_HELD, "right" => RIGHT_OPTION_HELD, "with Ctrl" => OPTION_HELD | CTRL_HELD,
       "with Command" => OPTION_HELD | COMMAND_HELD)
  test "keeps a key with Option from the input method when Option does not compose" do |held|
    @held_key.option_composes = false
    press(LEFT_OPTION, held: OPTION_HELD)
    assert_true @sdl.wanted
    press(A, held:)
    assert_false @sdl.wanted
    2.times do
      assert_nil repeat(A, held:)
      assert_false @sdl.wanted
    end
    release(A)
    assert_true @sdl.wanted
  end

  test "asks the input method about the next plain key when Option does not compose" do
    @held_key.option_composes = false
    press(A, held: OPTION_HELD)
    press(B)
    assert_true @sdl.wanted
    type("b")
    assert_equal "b", repeat(B)
  end

  test "can let Option compose again" do
    @held_key.option_composes = false
    press(A, held: OPTION_HELD)
    @held_key.option_composes = true
    press(B, held: OPTION_HELD)
    assert_true @sdl.wanted
  end

  # The letter goes on with its own text once Option is up.
  test "a held letter has no text while Option is held and does not compose" do
    @held_key.option_composes = false
    press(A, "a")
    press(LEFT_OPTION, held: OPTION_HELD)
    assert_nil repeat(A, held: OPTION_HELD)
    assert_false @sdl.wanted
    release(LEFT_OPTION)
    assert_equal "a", repeat(A)
  end

  test "lets the input method finish what it composes, also with Option" do
    @held_key.option_composes = false
    press(A)
    compose("あ")
    press(B, held: OPTION_HELD)
    assert_true @sdl.wanted
    assert_nil repeat(B, held: OPTION_HELD)
    assert_true @sdl.wanted
    compose("")
    press(B, held: OPTION_HELD)
    assert_false @sdl.wanted
  end

  test "does not lose text that waits in the queue when Option does not compose" do
    @held_key.option_composes = false
    @sdl.queued = 1
    press(A, held: OPTION_HELD)
    assert_true @sdl.wanted
    assert_nil repeat(A, held: OPTION_HELD)
    assert_true @sdl.wanted
    @sdl.queued = 0
    assert_nil repeat(A, held: OPTION_HELD)
    assert_false @sdl.wanted
  end

  test "remembers that repeated keys with Option have no text among others that have some" do
    @held_key.option_composes = false
    press(A, "a")
    key(Window::KEY_DOWN, A, 1)
    press(B, held: OPTION_HELD)
    2.times { key(Window::KEY_DOWN, B, 1, held: OPTION_HELD) }
    release(B)
    press(A, "a")
    key(Window::KEY_DOWN, A, 1)
    assert_equal(["a", nil, nil, "a", nil], Array.new(5) { @held_key.next_text })
  end

  test "ignores other events" do
    watch([Window::WAKE_UP].pack("L"))
    watch([Window::MOUSE_MOTION, 0, 1, 0, 1, A].pack("L*"))
    assert_nil @held_key.next_text
    assert_equal 0, @sdl.changes
  end
end
