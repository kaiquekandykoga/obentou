# frozen_string_literal: true

require "test_helper"

class KeyPressTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress
  NUM_LOCK = 0x1000

  test "parses chords in any order and letter case" do
    assert_equal KeyPress.new(key: "c", modifiers: KeyPress::CTRL | KeyPress::SHIFT), KeyPress.parse("Ctrl+Shift+C")
    assert_equal KeyPress.parse("shift+ctrl+c"), KeyPress.parse("ctrl+shift+c")
    assert_equal KeyPress.new(key: :page_up, modifiers: KeyPress::SHIFT), KeyPress.parse("shift+pageup")
    assert_equal KeyPress.new(key: "+", modifiers: KeyPress::SUPER), KeyPress.parse("cmd+plus")
    assert_equal KeyPress.new(key: :f5, modifiers: 0), KeyPress.parse("f5")
  end

  test "knows the other names of modifiers" do
    assert_equal KeyPress.parse("alt+x"), KeyPress.parse("option+x")
    assert_equal KeyPress.parse("super+x"), KeyPress.parse("command+x")
  end

  test "a repeated modifier counts once" do
    assert_equal KeyPress.parse("ctrl+c"), KeyPress.parse("ctrl+control+c")
    assert_equal KeyPress.parse("alt+x"), KeyPress.parse("alt+option+x")
  end

  data("unknown modifier" => "hyper+x", "unknown key" => "ctrl+banana", "empty" => "")
  test "rejects chords it does not understand" do |chord|
    assert_raise(ArgumentError) { KeyPress.parse(chord) }
  end

  data(%w[ctrl+shift+c pageup shift+pagedown plus ctrl+plus space cmd+= cmd+shift+= minus return escape f12 cmd+ctrl+f
          alt+é cmd+ctrl+alt+shift+/ up].to_h { |chord| [chord, chord] })
  test "is written as the chord that a binding takes" do |chord|
    press = KeyPress.parse(chord)
    assert_equal press, KeyPress.parse(press.to_s)
    assert_equal chord.sub("cmd", Obentou::Platform.macos? ? "cmd" : "super"), press.to_s
  end

  test "a key that no chord has still has a name" do
    assert_equal "caps_lock", KeyPress.from_sdl((1 << 30) | 57, 0).to_s
  end

  data("ctrl++" => "ctrl+plus", "ctrl+shift++" => "ctrl+shift+plus", "cmd++" => "cmd+plus", "+" => "plus")
  test "the plus key is written as itself" do |chord|
    assert_equal KeyPress.parse(chord), KeyPress.parse(data_label)
  end

  data(["", "ctrl+", "ctrl", "++", "+ctrl", "ctrl+++", "+c", "c+", "ctrl++c", nil].to_h { |text| [text.inspect, text] })
  test "rejects a plus that is no key and joins nothing" do |chord|
    assert_raise(ArgumentError) { KeyPress.parse(chord) }
  end

  test "translates SDL keys" do
    assert_equal KeyPress.parse("ctrl+c"), KeyPress.from_sdl("c".ord, 0x40)
    assert_equal KeyPress.parse("alt+left"), KeyPress.from_sdl((1 << 30) | 80, 0x100)
    assert_equal KeyPress.parse("f12"), KeyPress.from_sdl((1 << 30) | 69, 0)
    assert_nil KeyPress.from_sdl((1 << 30) | 300, 0x40)
  end

  test "tells the right Alt, which chooses characters on many keyboards, but not on a Mac" do
    press = ->(state, platform) { KeyPress.from_sdl("q".ord, state, platform:) }
    assert_true press.call(0x200, :linux).right_alt
    assert_true press.call(0x300, :bsd).right_alt
    assert_equal [false, false], [press.call(0x100, :linux).right_alt, press.call(0x200, :macos).right_alt]
    assert_equal KeyPress::ALT, press.call(0x200, :linux).modifiers
  end

  test "translates the keypad" do
    scancodes = [*84..87, *89..99, 103]
    keys = scancodes.map { |scancode| KeyPress.from_sdl((1 << 30) | scancode, NUM_LOCK)&.key }
    assert_equal "/*-+1234567890.=".chars, keys
    assert_equal KeyPress.parse("return"), KeyPress.from_sdl((1 << 30) | 88, 0)
    assert_equal KeyPress.parse("ctrl+minus"), KeyPress.from_sdl((1 << 30) | 86, 0x40)
  end

  test "without Num Lock the keypad moves the cursor, but not on a Mac" do
    scancodes = (89..99).map { |scancode| (1 << 30) | scancode }
    keys = ->(state, platform) { scancodes.map { |code| KeyPress.from_sdl(code, state, platform:)&.key } }
    moves = %i[end down page_down left begin right home up page_up insert delete]
    assert_equal moves, keys.call(0, :linux)
    assert_equal moves, keys.call(0, :bsd)
    assert_equal "1234567890.".chars, keys.call(NUM_LOCK, :linux)
    assert_equal "1234567890.".chars, keys.call(0, :macos)
    assert_equal KeyPress.parse("ctrl+left"), KeyPress.from_sdl((1 << 30) | 92, 0x40, platform: :linux)
    assert_equal "+", KeyPress.from_sdl((1 << 30) | 87, 0, platform: :linux).key
  end

  # As in X11 and Wayland, which report no text for the first and a digit for
  # the second.
  test "shift turns Num Lock around on the keypad, but not on a Mac" do
    seven = (1 << 30) | 95
    assert_equal KeyPress.parse("shift+home"), KeyPress.from_sdl(seven, NUM_LOCK | 1, platform: :linux)
    assert_equal KeyPress.parse("shift+7"), KeyPress.from_sdl(seven, 1, platform: :bsd)
    assert_equal KeyPress.parse("shift+7"), KeyPress.from_sdl(seven, 1, platform: :macos)
  end

  data(
    "Cyrillic" => ["с", 0x40, 6, "ctrl+c"], "Greek with Cmd" => ["ψ", 0x400, 6, "cmd+c"],
    "a digit" => ["१", 0x40, 30, "ctrl+1"], "zero" => ["०", 0x40, 39, "ctrl+0"], "a sign" => ["х", 0x40, 47, "ctrl+["],
    "the last" => ["ю", 0x40, 56, "ctrl+/"], "with Shift" => ["с", 0x41, 6, "ctrl+shift+c"]
  )
  test "shortcuts use the US key when the layout has no Latin letters" do |(character, state, scancode, chord)|
    assert_equal KeyPress.parse(chord), KeyPress.from_sdl(character.ord, state, scancode)
  end

  data(
    "a Latin letter" => ["ö", 0x40, 51], "a dead key" => ["´", 0x40, 46], "ASCII" => ["a", 0x40, 20],
    "no shortcut" => ["с", 0, 6], "an unknown place" => ["с", 0x40, 100], "no place" => ["с", 0x40, nil]
  )
  test "keeps the character of the layout otherwise" do |(character, state, scancode)|
    assert_equal character, KeyPress.from_sdl(character.ord, state, scancode).key
  end

  data(
    "left_control" => 224, "left_shift" => 225, "left_alt" => 226, "left_super" => 227, "right_control" => 228,
    "right_shift" => 229, "right_alt" => 230, "right_super" => 231, "caps_lock" => 57, "num_lock" => 83,
    "scroll_lock" => 71, "print_screen" => 70, "pause" => 72, "menu" => 101
  )
  test "keys that only some programs want are silent" do |scancode|
    press = KeyPress.from_sdl((1 << 30) | scancode, 0)
    assert_equal data_label.to_sym, press.key
    assert_true press.silent?
  end

  test "other keys are not silent" do
    %w[a return f13 left begin ctrl+shift+a].each { |chord| assert_false KeyPress.parse(chord).silent?, chord }
  end

  test "knows which keys only change others" do
    changes = ->(scancode) { KeyPress.from_sdl((1 << 30) | scancode, 0).modifier? }
    assert_equal [true] * 11, [*224..231, 57, 83, 71].map(&changes)
    assert_equal [false] * 4, [70, 72, 101, 80].map(&changes)
  end

  test "tells Caps Lock and Num Lock, but no Num Lock on a Mac" do
    locks = ->(state, platform) { KeyPress.from_sdl("a".ord, state, platform:).locks }
    assert_equal KeyPress::CAPS_LOCK | KeyPress::NUM_LOCK, locks.call(0x3000, :linux)
    assert_equal KeyPress::CAPS_LOCK, locks.call(0x3000, :macos)
    assert_equal 0, locks.call(0x0001, :linux)
    assert_equal [64, 128], [KeyPress::CAPS_LOCK, KeyPress::NUM_LOCK]
  end

  # Its keys have one sign each: Shift gives no other one.
  test "shift gives a key of the keypad no other character" do
    press = ->(scancode, state) { KeyPress.from_sdl((1 << 30) | scancode, state, platform: :macos) }
    keypad = [89, 84, 103].map { |scancode| press.call(scancode, 1).character }
    assert_equal ["1", "/", "="], keypad
    assert_equal ["!", "?"], [KeyPress.parse("shift+1"), KeyPress.parse("shift+/")].map(&:character)
  end

  test "tells the keypad from the other keys" do
    assert_true KeyPress.from_sdl((1 << 30) | 88, 0).keypad
    assert_true KeyPress.from_sdl((1 << 30) | 92, 0, platform: :linux).keypad
    assert_false KeyPress.from_sdl(13, 0, 40).keypad
    assert_false KeyPress.from_sdl((1 << 30) | 80, 0, 80).keypad
  end

  test "knows the US key, and the one of the layout that it replaces in a shortcut" do
    press = KeyPress.from_sdl("с".ord, 0x40, 6)
    assert_equal %w[c c с], [press.key, press.us_key, press.layout_key]
    press = KeyPress.from_sdl("с".ord, 0, 6)
    assert_equal %w[с c с], [press.key, press.us_key, press.layout_key]
    press = KeyPress.parse("ctrl+c")
    assert_equal [nil, "c"], [press.us_key, press.layout_key]
  end

  test "a key has the same place whatever is held or locked" do
    states = [0, 1, NUM_LOCK, NUM_LOCK | 1, 0x40]
    seven = states.map { |state| KeyPress.from_sdl((1 << 30) | 95, state, platform: :linux) }
    assert_equal [:home, "7"], seven.map(&:key).uniq
    assert_equal [95], seven.map(&:place).uniq
    assert_equal 4, KeyPress.from_sdl("a".ord, 1, 4).place
    assert_equal [nil, nil], [KeyPress.from_sdl("a".ord, 0, 0), KeyPress.parse("a")].map(&:place)
  end

  # Bindings are found with these as the keys of a hash.
  test "presses of the same chord are equal, whatever else is known about them" do
    plain = KeyPress.parse("ctrl+5")
    press = KeyPress.from_sdl((1 << 30) | 93, 0x2040, 93, platform: :macos)
    assert_equal [true, KeyPress::CAPS_LOCK], [press.keypad, press.locks]
    assert_equal plain, press
    assert_equal :found, { plain => :found }[press]
    assert_not_equal KeyPress.parse("5"), press
    assert_not_equal plain, plain.with(right_alt: true)
    assert_not_equal plain, "ctrl+5"
  end
end
