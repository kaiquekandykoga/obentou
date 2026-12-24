# frozen_string_literal: true

require "test_helper"
require_relative "controller_fakes"

# Every key has to reach the program exactly once, whatever it asked for.
class ControllerKeysTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress

  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 4)
    @config = Obentou::Config.new
    @config.option_as_alt(true)
    @app = ControllerFakes::FakeApp.new(@terminal, @config)
    @input = Obentou::Input::Controller.new(@app)
  end

  def flags(flags) = @terminal.feed("\e[=#{flags}u")

  # One round of the main loop.
  def batch(*events)
    @input.start_batch
    events.each do |name, value, action|
      case name
      when :key then @input.key(value.is_a?(String) ? KeyPress.parse(value) : value, action || :press)
      when :text then @input.text(value)
      when :preedit then @input.preedit = value
      end
    end
    @input.end_batch
    @app.sent.dup.tap { @app.sent.clear }
  end

  def modifier(scancode, state = 0) = KeyPress.from_sdl((1 << 30) | scancode, state)

  data("nothing" => [0, "aA", ""], "disambiguate" => [1, "aA", ""], "events" => [3, "aA", ""],
       "all keys" => [8, "\e[97u\e[97;2u", ""], "with events" => [11, "\e[97u\e[97;2u", "\e[97;1:3u"],
       "with text" => [31, "\e[97;;97u\e[97:65;2;65u", "\e[97;1:3u"])
  test "text arrives once" do |(flags, pressed, released)|
    flags(flags)
    assert_equal pressed, batch([:key, "a"], [:text, "a"], [:key, "shift+a"], [:text, "A"])
    assert_equal released, batch([:key, "a", :release])
  end

  test "keys without text arrive once" do
    flags(31)
    assert_equal "\e[97;5u", batch([:key, "ctrl+a"], [:text, "a"])
    assert_equal "\e[97;5:3u", batch([:key, "ctrl+a", :release])
    assert_equal "\e[A\e[1;1:2A\e[1;1:3A", batch([:key, "up"], [:key, "up", :repeat], [:key, "up", :release])
  end

  test "programs that want no releases get none" do
    [0, 1, 8].each do |flags|
      flags(flags)
      batch([:key, "up"])
      assert_empty batch([:key, "up", :release])
    end
  end

  test "the release of a key that was pressed before the program asked is not for it" do
    batch([:key, "return"])
    flags(31)
    assert_empty batch([:key, "return", :release])
  end

  test "a binding uses the key, its repeats and its release" do
    flags(31)
    @config.bind("ctrl+x", :copy)
    assert_empty batch([:key, "ctrl+x"], [:text, "x"], [:key, "ctrl+x", :repeat], [:key, "ctrl+x", :release])
    assert_equal %i[copy copy], @app.bound
    assert_empty batch([:key, "ctrl+x"], [:key, "x", :repeat], [:text, "x"], [:key, "x", :release])
    assert_equal "\e[120;;120u", batch([:key, "x"], [:text, "x"])
  end

  data("disambiguate" => 1, "events" => 3, "all keys" => 8, "everything" => 31, "nothing" => 0)
  test "an input method gets its keys, and the program only the result" do |flags|
    flags(flags)
    assert_empty batch([:key, "k"], [:preedit, "k"], [:key, "k", :release])
    assert_empty batch([:key, "a"], [:preedit, "か"], [:key, "a", :release])
    sent = batch([:key, "return"], [:preedit, ""], [:text, "か"], [:key, "return", :release])
    assert_equal flags == 31 ? "\e[0;;12363u" : "か", sent
  end

  test "a dead key and the key after it give one character" do
    flags(31)
    assert_empty batch([:key, "´"], [:preedit, "´"])
    assert_equal "\e[0;;233u", batch([:key, "e"], [:preedit, ""], [:text, "é"])
  end

  test "AltGr gives its character, and Option too when it is not Alt" do
    at = KeyPress.from_sdl("q".ord, 0x200, platform: :linux)
    { 0 => "@", 1 => "@", 31 => "\e[0;;64u" }.each do |flags, sent|
      flags(flags)
      assert_equal sent, batch([:key, at], [:text, "@"]), flags.to_s
    end
    @config.option_as_alt(false)
    { 0 => "å", 1 => "å", 31 => "\e[0;;229u" }.each do |flags, sent|
      flags(flags)
      assert_equal sent, batch([:key, "alt+a"], [:text, "å"]), flags.to_s
    end
  end

  test "text that is too long for one event arrives as a whole" do
    flags(31)
    assert_equal "\e[97;;97u\e[0;;98u", batch([:key, "a"], [:text, "a"], [:text, "b"])
  end

  test "modifiers are reported, but leave the selection and the view alone" do
    @terminal.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @terminal.screen.scroll_viewport(1)
    @input.mouse_down(:left, 5, 5, 2, 0)
    assert_empty batch([:key, modifier(225, 1)])
    flags(31)
    assert_equal "\e[57441;2u\e[57441;1:3u", batch([:key, modifier(225, 1)], [:key, modifier(225), :release])
    assert_not_nil @input.selection
    assert_equal 1, @terminal.screen.scroll_offset
  end

  # Without Num Lock.
  def middle(state = 0) = KeyPress.from_sdl((1 << 30) | 93, state, platform: :linux)

  test "the 5 of the keypad goes to the program as the arrows do" do
    @terminal.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @terminal.screen.scroll_viewport(1)
    @input.mouse_down(:left, 5, 5, 2, 0)
    assert_equal "\e[E\e[1;5E", batch([:key, middle], [:key, middle, :release], [:key, middle(0x40)])
    assert_equal [nil, 0], [@input.selection, @terminal.screen.scroll_offset]
    flags(31)
    assert_equal "\e[E\e[1;1:2E\e[1;1:3E", batch([:key, middle], [:key, middle, :repeat], [:key, middle, :release])
  end

  test "the 5 of the keypad can be bound, and is not for the program while something is written" do
    @config.bind("ctrl+begin", :copy)
    assert_empty batch([:key, middle(0x40)])
    assert_equal [:copy], @app.bound
    assert_empty batch([:preedit, "か"], [:key, middle])
    batch([:preedit, ""])
    @input.search
    assert_empty batch([:key, middle], [:key, middle, :release])
  end

  test "keys that are held when the window loses the focus are released once" do
    flags(31)
    batch([:key, modifier(224, 0x40)], [:key, "ctrl+up"])
    @input.release_keys
    assert_equal "\e[57442;1:3u\e[1;1:3A", batch
    assert_empty batch([:key, "up", :release], [:key, modifier(224), :release])
  end
end
