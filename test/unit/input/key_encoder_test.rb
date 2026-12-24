# frozen_string_literal: true

require "test_helper"

class KeyEncoderTest < Test::Unit::TestCase
  def encode(chord, *modes, **)
    Obentou::Input::KeyEncoder.new(**).encode(Obentou::Input::KeyPress.parse(chord), modes)
  end

  data(
    "return" => "\r", "tab" => "\t", "shift+tab" => "\e[Z", "backspace" => "\x7F", "ctrl+backspace" => "\b",
    "alt+backspace" => "\e\x7F", "escape" => "\e", "up" => "\e[A", "ctrl+right" => "\e[1;5C", "home" => "\e[H",
    "begin" => "\e[E", "ctrl+begin" => "\e[1;5E", "alt+shift+begin" => "\e[1;4E",
    "shift+end" => "\e[1;2F", "delete" => "\e[3~", "ctrl+delete" => "\e[3;5~", "pageup" => "\e[5~", "f1" => "\eOP",
    "shift+f1" => "\e[1;2P", "f5" => "\e[15~", "alt+f12" => "\e[24;3~", "ctrl+c" => "\x03", "ctrl+space" => "\0",
    "ctrl+[" => "\e", "ctrl+/" => "\x1F", "ctrl+alt+a" => "\e\x01", "alt+b" => "\eb", "alt+shift+b" => "\eB",
    "ctrl+shift+a" => "\x01", "alt+return" => "\e\r", "ctrl+`" => "\0"
  )
  test "encodes keys like xterm" do |expected|
    assert_equal expected, encode(data_label)
  end

  data(
    "ctrl+shift+/" => "\x7F", "ctrl+shift+-" => "\x1F", "ctrl+shift+2" => "\0", "ctrl+shift+6" => "\x1E",
    "ctrl+shift+3" => "\e", "ctrl+shift+`" => "\0", "ctrl+shift+a" => "\x01", "ctrl+alt+shift+/" => "\e\x7F"
  )
  test "ctrl and shift use the other half of a key when it has a control character" do |expected|
    assert_equal expected, encode(data_label)
  end

  data("a digit" => [89, 0x101, "\e1"], "a sign with a control character" => [84, 0x41, "\x1F"],
       "a digit with Ctrl" => [89, 0x41, "1"])
  test "shift gives a key of the keypad no other sign" do |(scancode, state, sent)|
    press = Obentou::Input::KeyPress.from_sdl((1 << 30) | scancode, state, scancode, platform: :macos)
    assert_equal sent, Obentou::Input::KeyEncoder.new.encode(press)
  end

  data("f20" => "\e[34~", "f21" => "\e[42~", "f22" => "\e[43~", "f23" => "\e[44~", "shift+f24" => "\e[45;2~")
  test "encodes the function keys of large keyboards" do |expected|
    assert_equal expected, encode(data_label)
  end

  # Not every system reports the text of a key while Ctrl is held.
  data(
    "ctrl+1" => "1", "ctrl+9" => "9", "ctrl+0" => "0", "ctrl+=" => "=", "ctrl+;" => ";", "ctrl+," => ",",
    "ctrl+shift+1" => "!", "ctrl+shift+=" => "+", "ctrl+shift+é" => "É", "ctrl+alt+." => "\e."
  )
  test "ctrl changes nothing about a key without a control character" do |expected|
    assert_equal expected, encode(data_label)
  end

  # Alt and Caps Lock, as SDL reports them.
  data(
    "a letter" => ["a", 0, nil, "\eA"], "with Shift" => ["a", 1, nil, "\ea"], "another letter" => ["é", 0, nil, "\eÉ"],
    "no capital" => ["ß", 0, nil, "\eß"], "a digit" => ["1", 0, nil, "\e1"],
    "a digit with Shift" => ["1", 1, nil, "\e!"], "a sign" => ["-", 0, nil, "\e-"],
    "a known text" => ["a", 1, "A", "\eA"], "with Ctrl" => ["a", 0x40, nil, "\e\x01"]
  )
  test "Caps Lock gives the capital of a letter with alt, and turns Shift around" do |(key, state, text, sent)|
    press = Obentou::Input::KeyPress.from_sdl(key.ord, 0x100 | 0x2000 | state, platform: :linux)
    assert_equal sent, Obentou::Input::KeyEncoder.new.encode(press, text:)
  end

  test "Caps Lock changes no control character and no sequence" do
    press = ->(state) { Obentou::Input::KeyPress.from_sdl("a".ord, 0x2000 | state, 4, platform: :linux) }
    assert_equal "\x01", Obentou::Input::KeyEncoder.new.encode(press.call(0x40))
    assert_equal "\e[97;3u", Obentou::Input::KeyEncoder.new(flags: 1).encode(press.call(0x100))
    assert_equal "\e[97;67u", Obentou::Input::KeyEncoder.new(flags: 8).encode(press.call(0x100))
  end

  test "honours application cursor keys" do
    assert_equal "\eOA", encode("up", :app_cursor)
    assert_equal "\eOH", encode("home", :app_cursor)
    assert_equal "\eOE", encode("begin", :app_cursor)
    assert_equal "\e[1;2A", encode("shift+up", :app_cursor)
  end

  test "return sends a line feed too in newline mode" do
    assert_equal "\r\n", encode("return", :newline)
    assert_equal "\e\r\n", encode("alt+return", :newline)
    assert_equal "\t", encode("tab", :newline)
  end

  test "a letter without a capital stays one letter" do
    assert_equal "\eß", encode("alt+shift+ß")
  end

  test "leaves printable keys to text input" do
    assert_nil encode("a")
    assert_nil encode("shift+a")
    assert_nil encode("space")
  end

  test "lets the option key compose characters when it is not alt" do
    assert_nil encode("alt+b", alt_sends_escape: false)
    assert_equal "\e[1;3D", encode("alt+left", alt_sends_escape: false)
  end

  test "does not send command shortcuts" do
    assert_nil encode("cmd+a")
    assert_nil encode("cmd+left")
  end
end
