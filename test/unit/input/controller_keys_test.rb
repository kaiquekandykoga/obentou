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

  test "a key that is held switches full screen or reloads once" do
    flags(31)
    @config.bind("ctrl+t", :toggle_fullscreen)
    @config.bind("ctrl+r", :reload_config)
    @config.bind("ctrl+b", block = ->(_) {})
    { "ctrl+t" => [:toggle_fullscreen], "ctrl+r" => [:reload_config], "ctrl+b" => [block] * 3 }.each do |chord, runs|
      2.times do
        assert_empty batch([:key, chord], [:key, chord, :repeat], [:key, chord, :repeat], [:key, chord, :release])
        assert_equal runs, @app.bound, chord
        @app.bound.clear
      end
    end
  end

  def seven(state) = KeyPress.from_sdl((1 << 30) | 95, state, platform: :linux)

  data("Shift" => [0x1000, 0x1001, "\e[57406;129;55u", "\e[57406;130:3u"],
       "Num Lock" => [0, 0x1000, "\e[57423u", "\e[57423;129:3u"])
  test "a key of the keypad is released as it was pressed, after a change of" do |(before, after, pressed, released)|
    flags(31)
    assert_equal pressed, batch([:key, seven(before)], *([[:text, "7"]] if before.positive?))
    assert_equal released, batch([:key, seven(after), :release])
    assert_empty batch([:key, seven(before), :release])
  end

  test "a key of the keypad that a binding has used stays away from the program after a change of Shift" do
    @config.bind("home", :copy)
    assert_empty batch([:key, seven(0)], [:key, seven(1), :repeat], [:text, "7"], [:key, seven(1), :release])
    assert_equal "7", batch([:key, seven(1)], [:text, "7"])
  end

  data(
    "ctrl goes first" => [3, [[:key, "ctrl+a"]], "\e[97;5u", "a", "\e[97;1:3u"],
    "a control character" => [2, [[:key, "ctrl+a"]], "\x01", "a", "\e[97;1:3u"],
    "Alt goes first" => [2, [[:key, "alt+b"]], "\eb", "b", "\e[98;1:3u"],
    "text, then ctrl" => [3, [[:key, "a"], [:text, "a"]], "a", "ctrl+a", ""],
    "text, then alt" => [3, [[:key, "a"], [:text, "a"]], "a", "alt+a", ""],
    "a key with its text, then alt" => [27, [[:key, "1"], [:text, "1"]], "\e[49;;49u", "alt+1", "\e[49;3:3u"],
    "a repeat that is a sequence" =>
      [3, [[:key, "a"], [:text, "a"], [:key, "ctrl+a", :repeat]], "a\e[97;5:2u", "a", "\e[97;1:3u"],
    "a repeat that is text" =>
      [3, [[:key, "ctrl+a"], [:key, "a", :repeat], [:text, "a"]], "\e[97;5ua", "a", "\e[97;1:3u"],
    "return, then ctrl" => [3, [[:key, "return"]], "\r", "ctrl+return", ""],
    "escape, then ctrl" => [2, [[:key, "escape"]], "\e", "ctrl+escape", "\e[27;5:3u"]
  )
  test "how a key was sent decides about its release" do |(flags, events, pressed, released, sequence)|
    flags(flags)
    assert_equal pressed, batch(*events)
    assert_equal sequence, batch([:key, released, :release])
    assert_empty batch([:key, released, :release])
  end

  test "a character that Option or AltGr composed has no release" do
    flags(27)
    at = KeyPress.from_sdl("q".ord, 0x200, 20, platform: :linux)
    assert_equal "\e[0;;64u", batch([:key, at], [:text, "@"])
    assert_empty batch([:key, KeyPress.from_sdl("q".ord, 0, 20, platform: :linux), :release])
    @config.option_as_alt(false)
    assert_equal "\e[0;;229u", batch([:key, "alt+a"], [:text, "å"])
    assert_empty batch([:key, "a", :release])
  end

  test "a character of AltGr has no release while ctrl is held" do
    flags(3)
    assert_equal "@", batch([:key, KeyPress.from_sdl("q".ord, 0x200, 20, platform: :linux)], [:text, "@"])
    assert_empty batch([:key, KeyPress.from_sdl("q".ord, 0x40, 20, platform: :linux), :release])
  end

  test "a key is released while Option is held, which would compose another text" do
    @config.option_as_alt(false)
    flags(27)
    assert_equal "\e[49;;49u", batch([:key, "1"], [:text, "1"])
    assert_equal "\e[49;3:3u", batch([:key, "alt+1", :release])
  end

  test "only keys that were sent as such are released when the window loses the focus" do
    flags(3)
    batch([:key, "a"], [:text, "a"], [:key, "ctrl+b"], [:key, "return"])
    @input.release_keys
    assert_equal "\e[98;1:3u", batch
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

  test "keys work again when the focus is lost before the input method has finished" do
    batch([:key, "k"], [:preedit, "k"])
    @input.lose_focus
    assert_nil @input.preedit
    assert_equal "\e\r", batch([:key, "escape"], [:key, "return"])
    assert_equal "か", batch([:preedit, ""], [:text, "か"])
  end

  SWITCH = "ctrl+alt+space"

  def switch_input_source_with(chord) = @app.system_shortcuts = [KeyPress.parse(chord)]

  data("legacy" => ["", true, "\e\0", "a"], "legacy, Option composes" => ["", false, "\0", "a"],
       "modifyOtherKeys" => ["\e[>4;2m", true, "\e[27;7;32~", "a"],
       "modifyOtherKeys, Option composes" => ["\e[>4;2m", false, "\e[27;5;32~", "a"],
       "kitty" => ["\e[=1u", true, "\e[32;7u", "a"], "kitty, everything" => ["\e[=31u", true, "\e[32;7u", "\e[97;;97u"])
  test "a shortcut of the system stays away from the program" do |(mode, option_as_alt, sequence, typed)|
    @config.option_as_alt(option_as_alt)
    @terminal.feed(mode)
    assert_equal sequence, batch([:key, SWITCH])
    batch([:key, SWITCH, :release])
    switch_input_source_with(SWITCH)
    assert_empty batch([:key, SWITCH], [:text, " "], [:key, SWITCH, :repeat], [:text, " "], [:key, SWITCH, :release])
    assert_equal typed, batch([:key, "a"], [:text, "a"])
    assert_equal typed * 2, batch([:key, SWITCH], [:key, "a"], [:text, "a"]) + batch([:key, "a"], [:text, "a"])
  end

  data("nothing" => [0, "あ"], "everything" => [31, "\e[0;;12354u"])
  test "what the input method writes after a shortcut of the system arrives" do |(flags, sent)|
    flags(flags)
    switch_input_source_with(SWITCH)
    assert_equal sent, batch([:key, SWITCH], [:preedit, "あ"], [:preedit, ""], [:text, "あ"])
    assert_empty batch([:key, SWITCH])
    assert_equal sent, batch([:text, "あ"])
  end

  test "a shortcut of the system stays away when its modifiers go first" do
    flags(31)
    switch_input_source_with(SWITCH)
    assert_empty batch([:key, SWITCH], [:key, "space", :repeat], [:text, " "], [:key, "space", :release])
    assert_equal "\e[32;;32u", batch([:key, "space"], [:text, " "])
  end

  test "a shortcut of the system leaves the selection and the view alone" do
    @terminal.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @terminal.screen.scroll_viewport(1)
    @input.mouse_down(:left, 5, 5, 2, 0)
    switch_input_source_with(SWITCH)
    batch([:key, SWITCH], [:text, " "], [:key, SWITCH, :release])
    assert_not_nil @input.selection
    assert_equal 1, @terminal.screen.scroll_offset
  end

  test "a shortcut of the system is left to the input method while something is written" do
    switch_input_source_with(SWITCH)
    assert_empty batch([:preedit, "か"], [:key, SWITCH])
    assert_equal "か", @input.preedit
    assert_equal "か", batch([:preedit, ""], [:text, "か"])
  end

  test "a binding and a dialog come before a shortcut of the system" do
    switch_input_source_with("ctrl+x")
    @config.bind("ctrl+x", :copy)
    assert_empty batch([:key, "ctrl+x"])
    assert_equal [:copy], @app.bound
    @input.search
    switch_input_source_with("a")
    assert_empty batch([:key, "a"], [:text, "a"])
    assert_match(/a/, @input.dialog.bar.first)
  end
end
