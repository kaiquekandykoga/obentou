# frozen_string_literal: true

require "test_helper"

class KeyPressTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress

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

  test "translates SDL keys" do
    assert_equal KeyPress.parse("ctrl+c"), KeyPress.from_sdl("c".ord, 0x40)
    assert_equal KeyPress.parse("alt+left"), KeyPress.from_sdl((1 << 30) | 80, 0x100)
    assert_equal KeyPress.parse("f12"), KeyPress.from_sdl((1 << 30) | 69, 0)
    assert_nil KeyPress.from_sdl((1 << 30) | 224, 0x40)
  end

  test "translates the keypad" do
    scancodes = [*84..87, *89..99, 103]
    keys = scancodes.map { |scancode| KeyPress.from_sdl((1 << 30) | scancode, 0)&.key }
    assert_equal "/*-+1234567890.=".chars, keys
    assert_equal KeyPress.parse("return"), KeyPress.from_sdl((1 << 30) | 88, 0)
    assert_equal KeyPress.parse("ctrl+minus"), KeyPress.from_sdl((1 << 30) | 86, 0x40)
  end
end
