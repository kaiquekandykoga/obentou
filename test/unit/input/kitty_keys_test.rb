# frozen_string_literal: true

require "test_helper"

# The tables of https://sw.kovidgoyal.net/kitty/keyboard-protocol/
class KittyKeysTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress
  KeyEncoder = Obentou::Input::KeyEncoder
  DISAMBIGUATE = 1
  EVENTS = 2
  ALTERNATES = 4
  ALL = 8
  TEXT = 16

  def encode(press, flags, *modes, action: :press, text: nil, option: true)
    press = KeyPress.parse(press) if press.is_a?(String)
    KeyEncoder.new(alt_sends_escape: option, flags:).encode(press, modes, action:, text:)
  end

  def sdl(key, state = 0, place = nil, platform: :linux)
    symbol = key.is_a?(Integer) ? (1 << 30) | key : key.ord
    KeyPress.from_sdl(symbol, state, place, platform:)
  end

  FUNCTIONAL = {
    "escape" => "\e[27u", "insert" => "\e[2~", "delete" => "\e[3~", "left" => "\e[D", "right" => "\e[C",
    "up" => "\e[A", "down" => "\e[B", "pageup" => "\e[5~", "pagedown" => "\e[6~", "home" => "\e[H", "end" => "\e[F",
    "f1" => "\e[P", "f2" => "\e[Q", "f3" => "\e[13~", "f4" => "\e[S", "f5" => "\e[15~", "f6" => "\e[17~",
    "f7" => "\e[18~", "f8" => "\e[19~", "f9" => "\e[20~", "f10" => "\e[21~", "f11" => "\e[23~", "f12" => "\e[24~",
    **(13..24).to_h { |number| ["f#{number}", "\e[#{57_363 + number}u"] }
  }.freeze

  data(FUNCTIONAL)
  test "functional keys have the codes of the table" do |expected|
    [DISAMBIGUATE, ALL, 31].each { |flags| assert_equal expected, encode(data_label, flags, :app_cursor) }
  end

  data(
    "ctrl+up" => "\e[1;5A", "shift+f1" => "\e[1;2P", "ctrl+f3" => "\e[13;5~", "shift+insert" => "\e[2;2~",
    "alt+escape" => "\e[27;3u", "cmd+left" => "\e[1;9D", "ctrl+f13" => "\e[57376;5u",
    "ctrl+alt+shift+cmd+end" => "\e[1;16F"
  )
  test "functional keys report their modifiers" do |expected|
    assert_equal expected, encode(data_label, DISAMBIGUATE)
  end

  data(
    "ctrl+c" => "\e[99;5u", "ctrl+shift+a" => "\e[97;6u", "alt+a" => "\e[97;3u", "shift+alt+a" => "\e[97;4u",
    "ctrl+alt+a" => "\e[97;7u", "ctrl+[" => "\e[91;5u", "ctrl+space" => "\e[32;5u", "cmd+c" => "\e[99;9u",
    "ctrl+i" => "\e[105;5u", "ctrl+shift+3" => "\e[51;6u", "alt+space" => "\e[32;3u", "ctrl+é" => "\e[233;5u"
  )
  test "keys without text are told apart, by the character without shift" do |expected|
    assert_equal expected, encode(data_label, DISAMBIGUATE)
  end

  test "text stays text without the flag for all keys" do
    [1, 2, 3, 7, 23].each do |flags|
      ["a", "shift+a", "space", "shift+space", "é"].each do |chord|
        assert_nil encode(chord, flags), chord
        assert_nil encode(chord, flags, action: :release), chord
        assert_equal "x", encode(chord, flags, text: "x", action: :repeat), chord
      end
    end
  end

  data("return" => "\r", "tab" => "\t", "backspace" => "\x7F")
  test "the keys that a shell needs stay as they were, without events" do |expected|
    [1, 2, 3, 7, 23].each do |flags|
      assert_equal expected, encode(data_label, flags)
      assert_equal expected, encode(data_label, flags, action: :repeat)
      assert_nil encode(data_label, flags, action: :release)
      assert_nil encode("ctrl+#{data_label}", flags, action: :release)
    end
  end

  data("shift+return" => "\e[13;2u", "shift+tab" => "\e[9;2u", "ctrl+shift+tab" => "\e[9;6u",
       "ctrl+backspace" => "\e[127;5u", "alt+return" => "\e[13;3u")
  test "but not with a modifier" do |expected|
    assert_equal expected, encode(data_label, DISAMBIGUATE)
  end

  data("return" => ["\e[13u", 13], "tab" => ["\e[9u", 9], "backspace" => ["\e[127u", 127], "a" => ["\e[97u", 97],
       "space" => ["\e[32u", 32])
  test "every key is a sequence with the flag for all keys" do |(expected, code)|
    assert_equal expected, encode(data_label, ALL)
    assert_equal "\e[#{code};1:3u", encode(data_label, ALL | EVENTS, action: :release)
    assert_nil encode(data_label, ALL, action: :release)
  end

  test "reports events only on request" do
    assert_equal(["\e[A", "\e[A", nil], %i[press repeat release].map { |action| encode("up", 1, action:) })
    assert_equal(["\e[A", "\e[1;1:2A", "\e[1;1:3A"], %i[press repeat release].map { |action| encode("up", 3, action:) })
    assert_equal "\e[2;5:3~", encode("ctrl+insert", 3, action: :release)
    assert_equal "\e[27;1:3u", encode("escape", 3, action: :release)
    assert_equal "\e[97;5:3u", encode("ctrl+a", 3, action: :release)
    assert_equal "\e[13;1:2~", encode("f3", 3, action: :repeat)
  end

  test "events alone leave a press as it was" do
    assert_equal "\x01", encode("ctrl+a", EVENTS)
    assert_equal "\eb", encode("alt+b", EVENTS)
    assert_equal "\eOA", encode("up", EVENTS, :app_cursor)
    assert_equal "\e", encode("escape", EVENTS)
    assert_equal "\e[97;5:2u", encode("ctrl+a", EVENTS, action: :repeat)
    assert_equal "\e[97;5:3u", encode("ctrl+a", EVENTS, action: :release)
  end

  test "reports the shifted key and the one of a US keyboard" do
    assert_equal "\e[97:65;2u", encode("shift+a", ALL | ALTERNATES)
    assert_equal "\e[97;5u", encode("ctrl+a", DISAMBIGUATE | ALTERNATES)
    assert_equal "\e[61:43;6u", encode("ctrl+shift+=", DISAMBIGUATE | ALTERNATES)
    assert_equal "\e[1089::99;5u", encode(sdl("с", 0x40, 6), DISAMBIGUATE | ALTERNATES)
    assert_equal "\e[1089:1057:99;6u", encode(sdl("с", 0x41, 6), DISAMBIGUATE | ALTERNATES)
    assert_equal "\e[1089;5u", encode(sdl("с", 0x40, 6), DISAMBIGUATE)
    assert_equal "\e[97;5u", encode(sdl("a", 0x40, 4), DISAMBIGUATE | ALTERNATES)
    assert_equal "\e[1;2A", encode("shift+up", DISAMBIGUATE | ALTERNATES)
    assert_equal "\e[32;2u", encode("shift+space", ALL | ALTERNATES)
  end

  test "the text tells the shifted key of another layout" do
    assert_equal "\e[50:34;2u", encode("shift+2", ALL | ALTERNATES, text: "\"")
    assert_equal "\e[50:34;2;34u", encode("shift+2", ALL | ALTERNATES | TEXT, text: "\"")
    assert_equal "\e[50:34;4u", encode("alt+shift+2", 31, text: "\"")
    assert_equal "\e[97:65;6u", encode("ctrl+shift+a", 31, text: "a")
  end

  test "reports the text of a key" do
    flags = ALL | TEXT
    assert_equal "\e[97;2;65u", encode("shift+a", flags, text: "A")
    assert_equal "\e[97;;97u", encode("a", flags, text: "a")
    assert_equal "\e[97;;97:769u", encode("a", flags, text: "a\u0301")
    assert_equal "\e[97;1:2;97u", encode("a", flags | EVENTS, text: "a", action: :repeat)
    assert_equal "\e[97;1:3u", encode("a", flags | EVENTS, action: :release)
    assert_equal "\e[97u", encode("a", flags)
    assert_equal "\e[97;5u", encode("ctrl+a", flags, text: "a")
    assert_equal "\e[97;3u", encode("alt+a", flags, text: "å")
    assert_equal "\e[97u", encode("a", flags, text: "\u0085")
  end

  test "text that an input method or Option composed has no key" do
    encoder = KeyEncoder.new(alt_sends_escape: false, flags: ALL | TEXT)
    assert_equal "\e[0;;229u", encoder.encode(KeyPress.parse("alt+a"), [], text: "å")
    assert_equal "\e[0;;24321:24403u", encoder.encode_text("弁当")
    assert_equal "\e[0;;98u", encoder.encode_text("\0b\e")
    assert_equal "弁当", KeyEncoder.new(flags: ALL).encode_text("弁当")
    assert_equal "弁当", KeyEncoder.new(flags: 7).encode_text("弁当")
  end

  test "Option composes characters when it is not Alt" do
    assert_nil encode("alt+a", DISAMBIGUATE, option: false)
    assert_equal "å", encode("alt+a", DISAMBIGUATE, option: false, text: "å")
    assert_nil encode("alt+e", ALL | TEXT, option: false), "a dead key"
    assert_equal "\e[97;3u", encode("alt+a", ALL, option: false)
    assert_equal "\e[97;7u", encode("ctrl+alt+a", DISAMBIGUATE, option: false)
    assert_equal "\e[1;3D", encode("alt+left", DISAMBIGUATE, option: false)
  end

  test "AltGr chooses a character, and Alt does not" do
    press = sdl("q", 0x200)
    assert_equal "@", encode(press, 0, text: "@")
    assert_equal "\eq", encode(press, 0, text: "q")
    assert_equal "\eq", encode(press, 0)
    assert_equal "@", encode(press, DISAMBIGUATE, text: "@")
    assert_equal "\e[113;3u", encode(press, DISAMBIGUATE, text: "q")
    assert_equal "\e[0;;64u", encode(press, ALL | TEXT, text: "@")
  end

  test "the text tells the sign after Alt and Shift, as before" do
    assert_equal "\e\"", encode("alt+shift+2", 0, text: "\"")
    assert_equal "\e@", encode("alt+shift+2", 0)
    assert_nil encode("shift+2", 0)
    assert_nil encode("up", 0, action: :release)
    assert_equal "\e[A", encode("up", 0, action: :repeat)
  end

  KEYPAD = {
    **(0..9).to_h { |digit| [digit.to_s, [digit.zero? ? 98 : 88 + digit, 57_399 + digit]] },
    "." => [99, 57_409], "/" => [84, 57_410], "*" => [85, 57_411], "-" => [86, 57_412], "+" => [87, 57_413],
    "=" => [103, 57_415]
  }.freeze

  data(KEYPAD)
  test "the keypad has codes of its own" do |(scancode, code)|
    press = sdl(scancode, 0, platform: :macos)
    assert_nil encode(press, DISAMBIGUATE)
    assert_equal "\e[#{code}u", encode(press, ALL)
    assert_equal "\e[#{code};;#{data_label.ord}u", encode(press, ALL | TEXT, text: data_label)
    assert_equal "\e[#{code};5u", encode(sdl(scancode, 0x40, platform: :macos), DISAMBIGUATE)
  end

  data("left" => [92, 57_417], "right" => [94, 57_418], "up" => [96, 57_419], "down" => [90, 57_420],
       "page up" => [97, 57_421], "page down" => [91, 57_422], "home" => [95, 57_423], "end" => [89, 57_424],
       "insert" => [98, 57_425], "delete" => [99, 57_426], "enter" => [88, 57_414])
  test "so does the keypad without Num Lock" do |(scancode, code)|
    assert_equal "\e[#{code}u", encode(sdl(scancode), DISAMBIGUATE)
    assert_equal "\e[#{code};5:3u", encode(sdl(scancode, 0x40), 31, action: :release)
  end

  test "without a flag that tells them apart, the keypad is like the other keys" do
    assert_equal(["\eOA", "\r", "\eOE"], [96, 88, 93].map { |scancode| encode(sdl(scancode), EVENTS, :app_cursor) })
    assert_equal "\e[1;1:3A", encode(sdl(96), EVENTS, action: :release)
    assert_equal ["\e[E", "\e[1;5E"], [encode(sdl(93), 1), encode(sdl(93, 0x40), 1)]
  end

  data("left_shift" => [225, 57_441, 1], "left_control" => [224, 57_442, 0x40], "left_alt" => [226, 57_443, 0x100],
       "left_super" => [227, 57_444, 0x400], "right_shift" => [229, 57_447, 2], "right_control" => [228, 57_448, 0x80],
       "right_alt" => [230, 57_449, 0x200], "right_super" => [231, 57_450, 0x800], "caps_lock" => [57, 57_358, 0x2000],
       "scroll_lock" => [71, 57_359, 0], "num_lock" => [83, 57_360, 0x1000])
  test "modifiers are keys too with the flag for all keys" do |(scancode, code, state)|
    bits = { 0x2000 => 64, 0x1000 => 128 }.fetch(state) { KeyPress.modifiers_from_sdl(state) }
    parameter = bits.zero? ? "" : ";#{bits + 1}"
    assert_nil encode(sdl(scancode, state), 7)
    assert_equal "\e[#{code}#{parameter}u", encode(sdl(scancode, state), ALL)
    assert_equal "\e[#{code};1:3u", encode(sdl(scancode), ALL | EVENTS, action: :release)
  end

  data("print_screen" => [70, 57_361], "pause" => [72, 57_362], "menu" => [101, 57_363], "play" => [261, 57_428],
       "stop" => [260, 57_432], "next" => [258, 57_435], "previous" => [259, 57_436], "lower" => [129, 57_438],
       "raise" => [128, 57_439], "mute" => [127, 57_440])
  test "keys that had no sequence get one" do |(scancode, code)|
    assert_equal "\e[#{code}u", encode(sdl(scancode), DISAMBIGUATE)
    assert_nil encode(sdl(scancode), 0)
  end

  test "reports the locks, except for keys with text and the ones of a shell" do
    caps = 0x2000
    assert_equal "\e[1;65A", encode(sdl(82, caps), DISAMBIGUATE)
    assert_equal "\e[1;133A", encode(sdl(82, 0x1040), DISAMBIGUATE)
    assert_equal "\e[97;5u", encode(sdl("a", caps | 0x40), DISAMBIGUATE)
    assert_equal "\r", encode(sdl("\r", caps), DISAMBIGUATE)
    assert_equal "\e[13;2u", encode(sdl("\r", caps | 1), DISAMBIGUATE)
    assert_equal "\e[97;65u", encode(sdl("a", caps), ALL)
    assert_equal "\e[13;65u", encode(sdl("\r", caps), ALL)
    assert_equal "\e[A", encode(sdl(82, caps), 0)
  end

  test "tells when it needs the text of a key" do
    needs = lambda do |press, flags, option: true, action: :press|
      press = KeyPress.parse(press) if press.is_a?(String)
      KeyEncoder.new(alt_sends_escape: option, flags:).needs_text?(press, action:)
    end
    # With all keys as sequences, only the text tells that no input method took the key.
    assert_equal([false, false, true, true], [0, 7, ALL, ALL | TEXT].map { |flags| needs.call("a", flags) })
    assert_equal([true, true], [0, ALL | TEXT].map { |flags| needs.call(sdl("q", 0x200), flags) })
    assert_false needs.call("a", 31, action: :release)
    assert_equal([false] * 4, ["ctrl+a", "up", "cmd+a", "alt+a"].map { |chord| needs.call(chord, 31) })
    assert_true needs.call("alt+a", 31, option: false)
    assert_equal !Obentou::Platform.macos?, needs.call("alt+shift+2", 0)
  end
end
