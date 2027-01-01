# frozen_string_literal: true

require "test_helper"
require "fiddle"

class SystemShortcutsTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress

  SHIFT = 0x20000
  CONTROL = 0x40000
  OPTION = 0x80000
  COMMAND = 0x100000
  FUNCTION = 0x800000
  NO_CHARACTER = 65_535

  def shortcuts(*entries)
    Obentou::Input::SystemShortcuts.new(-> { entries }).tap(&:look)
  end

  def include?(entry, chord) = shortcuts(entry).include?(KeyPress.parse(chord))

  test "knows a shortcut by its character and exactly its modifiers" do
    entry = [32, 49, CONTROL | OPTION]
    assert_true include?(entry, "ctrl+alt+space")
    %w[space ctrl+space alt+space ctrl+alt+shift+space ctrl+alt+cmd+space ctrl+alt+a].each do |chord|
      assert_false include?(entry, chord), chord
    end
  end

  data("shift" => [SHIFT | CONTROL, "ctrl+shift+space"], "control" => [CONTROL, "ctrl+space"],
       "option" => [OPTION, "alt+space"], "command" => [COMMAND, "cmd+space"],
       "a bit that is no modifier" => [CONTROL | FUNCTION | 0x100, "ctrl+space"])
  test "reads the flag of" do |(flags, chord)|
    assert_true include?([32, 49, flags], chord)
  end

  test "knows a capital, and the character of the layout" do
    assert_true include?([75, 40, CONTROL], "ctrl+k")
    press = KeyPress.from_sdl("л".ord, 0x40, 14, platform: :macos) # The place of "k" on a US keyboard.
    assert_true shortcuts([107, 40, CONTROL]).include?(press)
    assert_true shortcuts(["л".ord, 40, CONTROL]).include?(press)
    assert_false shortcuts(["д".ord, 37, CONTROL]).include?(press)
  end

  test "leaves alone the key that has the character only on a US keyboard" do
    entry = ["q".ord, 0, CONTROL | OPTION]
    azerty = KeyPress.new(key: "a", modifiers: KeyPress::CTRL | KeyPress::ALT, us_key: "q")
    assert_false shortcuts(entry).include?(azerty)
    assert_true shortcuts(entry).include?(azerty.with(key: "q", layout_key: "q", us_key: "a"))
  end

  test "knows the function keys by their codes" do
    codes = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    codes.each.with_index(1) do |code, number|
      assert_true include?([NO_CHARACTER, code, FUNCTION], "f#{number}"), "F#{number}"
      assert_false include?([NO_CHARACTER, code, FUNCTION], "ctrl+f#{number}"), "F#{number}"
    end
    assert_true include?([NO_CHARACTER, 122, CONTROL | FUNCTION], "ctrl+f1")
  end

  test "ignores other keys without a character" do
    assert_false include?([NO_CHARACTER, 49, CONTROL], "ctrl+space")
  end

  test "never takes what the user types" do
    assert_false include?([97, 0, 0], "a")
    assert_false include?([97, 0, SHIFT], "shift+a")
  end

  test "reads the setting only when it looks" do
    entries = [[32, 49, CONTROL]]
    looks = 0
    shortcuts = Obentou::Input::SystemShortcuts.new(-> { (looks += 1) && entries })
    press = KeyPress.parse("ctrl+space")
    assert_false shortcuts.include?(press)
    shortcuts.look
    entries = []
    assert_true shortcuts.include?(press)
    assert_equal 1, looks
    shortcuts.look
    assert_false shortcuts.include?(press)
  end

  data("an error" => StandardError, "a missing function" => Fiddle::DLError, "a missing library" => LoadError)
  test "has no shortcuts after" do |error|
    answers = [-> { [[32, 49, CONTROL]] }, -> { raise error, "oops" }]
    shortcuts = Obentou::Input::SystemShortcuts.new(-> { answers.shift.call })
    2.times { shortcuts.look }
    assert_false shortcuts.include?(KeyPress.parse("ctrl+space"))
  end
end
