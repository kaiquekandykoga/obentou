# frozen_string_literal: true

require "test_helper"

# What xterm calls modifyOtherKeys.
class ModifiedKeysTest < Test::Unit::TestCase
  KeyEncoder = Obentou::Input::KeyEncoder
  KeyPress = Obentou::Input::KeyPress

  def encode(chord, level, text: nil, **)
    KeyEncoder.new(modify_other_keys: level, **).encode(KeyPress.parse(chord), text:)
  end

  data(
    "shift+return" => [2, 13], "ctrl+return" => [5, 13], "ctrl+shift+return" => [6, 13],
    "alt+shift+return" => [4, 13], "ctrl+alt+return" => [7, 13], "ctrl+tab" => [5, 9], "ctrl+shift+tab" => [6, 9],
    "shift+escape" => [2, 27], "ctrl+escape" => [5, 27], "ctrl+1" => [5, 49], "ctrl+9" => [5, 57],
    "ctrl+=" => [5, 61], "ctrl+," => [5, 44], "ctrl+-" => [5, 45], "ctrl+é" => [5, 233], "ctrl+alt+." => [7, 46],
    "ctrl+shift+a" => [6, 65], "ctrl+alt+shift+a" => [8, 65], "ctrl+shift+1" => [6, 33], "ctrl+shift+=" => [6, 43],
    "ctrl+shift+/" => [6, 63], "ctrl+shift+[" => [6, 123], "ctrl+shift+space" => [6, 32]
  )
  test "both levels tell what no other sequence can" do |(modifiers, code)|
    [1, 2].each { |level| assert_equal "\e[27;#{modifiers};#{code}~", encode(data_label, level), "level #{level}" }
  end

  data(
    "ctrl+c" => ["\x03", 5, 99], "ctrl+space" => ["\0", 5, 32], "ctrl+[" => ["\e", 5, 91], "ctrl+/" => ["\x1F", 5, 47],
    "ctrl+2" => ["\0", 5, 50], "ctrl+8" => ["\x7F", 5, 56], "ctrl+`" => ["\0", 5, 96],
    "ctrl+shift+2" => ["\0", 6, 64], "ctrl+shift+6" => ["\x1E", 6, 94], "ctrl+shift+-" => ["\x1F", 6, 95],
    "ctrl+alt+a" => ["\e\x01", 7, 97], "alt+b" => ["\eb", 3, 98], "alt+é" => ["\eé", 3, 233], "alt+1" => ["\e1", 3, 49],
    "alt+return" => ["\e\r", 3, 13], "alt+tab" => ["\e\t", 3, 9], "alt+escape" => ["\e\e", 3, 27],
    "alt+backspace" => ["\e\x7F", 3, 127], "shift+backspace" => ["\x7F", 2, 127],
    "alt+shift+tab" => ["\e\e[Z", 4, 9]
  )
  test "only level 2 changes what is well known" do |(known, modifiers, code)|
    assert_equal known, encode(data_label, 0)
    assert_equal known, encode(data_label, 1)
    assert_equal "\e[27;#{modifiers};#{code}~", encode(data_label, 2)
  end

  data("return" => "\r", "tab" => "\t", "escape" => "\e", "backspace" => "\x7F", "shift+tab" => "\e[Z",
       "ctrl+backspace" => "\b", "ctrl+alt+backspace" => "\e\b", "ctrl+right" => "\e[1;5C", "shift+f5" => "\e[15;2~",
       "ctrl+delete" => "\e[3;5~", "a" => nil, "shift+a" => nil, "shift+1" => nil, "shift+space" => nil,
       "cmd+a" => nil, "cmd+return" => nil, "ctrl+cmd+a" => nil)
  test "no level changes" do |sent|
    assert_equal([sent] * 3, (0..2).map { |level| encode(data_label, level) })
  end

  # tmux keeps Shift among the modifiers, and would not find the binding of "M-B".
  test "the sign that Alt and Shift give stands for Shift" do
    assert_equal "\e[27;3;66~", encode("alt+shift+b", 2)
    assert_equal "\e[27;3;62~", encode("alt+shift+.", 2)
    assert_equal "\e[27;3;58~", encode("alt+shift+.", 2, text: ":") # Of another keyboard.
  end

  test "Caps Lock gives the capital of a letter with Alt, and none with Ctrl" do
    press = ->(state) { KeyPress.from_sdl("a".ord, 0x2000 | state, 4, platform: :linux) }
    encoder = KeyEncoder.new(modify_other_keys: 2)
    assert_equal "\e[27;3;65~", encoder.encode(press.call(0x100))
    assert_equal "\e[27;3;97~", encoder.encode(press.call(0x101))
    assert_equal "\e[27;5;97~", encoder.encode(press.call(0x40))
  end

  test "text stays text" do
    encoder = KeyEncoder.new(modify_other_keys: 2)
    alt_gr = KeyPress.from_sdl("q".ord, 0x200, 20, platform: :linux)
    assert_equal "@", encoder.encode(alt_gr, text: "@")
    assert_equal "\e[27;3;113~", encoder.encode(alt_gr, text: "q")
    assert_equal "弁当", encoder.encode_text("弁当")
  end

  test "Option composes characters when it is not Alt" do
    assert_nil encode("alt+b", 2, alt_sends_escape: false)
    assert_equal "\e[27;5;97~", encode("ctrl+alt+a", 2, alt_sends_escape: false)
  end

  test "a key is not sent again when it is released" do
    encoder = KeyEncoder.new(modify_other_keys: 2)
    assert_nil encoder.encode(KeyPress.parse("ctrl+a"), action: :release)
    assert_equal "\e[27;5;97~", encoder.encode(KeyPress.parse("ctrl+a"), action: :repeat)
  end

  test "the protocol of kitty comes first" do
    assert_equal "\e[97;5u", encode("ctrl+a", 2, flags: 1)
    assert_equal "\x01", encode("ctrl+a", 2, flags: 2)
  end

  test "the terminal tells the level" do
    config = Obentou::Config.new
    terminal = Struct.new(:keyboard_flags, :modify_other_keys) { def mode?(_) = false }
    encoder = KeyEncoder.for(terminal.new(0, 2), config)
    assert_equal "\e[27;2;13~", encoder.encode(KeyPress.parse("shift+return"))
  end
end
