# frozen_string_literal: true

require "test_helper"
require_relative "controller_fakes"

# Everything that can be done, by its name.
class CommandPaletteTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress

  setup do
    @config = Obentou::Config.new
    @config.bind("ctrl+shift+p", :command_palette)
    @terminal = Obentou::Terminal.new(cols: 60, rows: 20)
    @app = ControllerFakes::FakeApp.new(@terminal, @config)
    @input = Obentou::Input::Controller.new(@app)
  end

  def press(chord, text = nil)
    @input.start_batch
    @input.key(KeyPress.parse(chord))
    @input.text(text) if text
    @input.end_batch
  end

  def type(text) = text.each_char { |char| press(char == " " ? "space" : char, char) }

  def run_command(text) = @terminal.feed("\e]133;A\a$ \e]133;B\a#{text}\r\n\e]133;C\aout\r\n\e]133;D;0\a")

  def entries = Obentou::Input::CommandPalette.new(@app).entries
  def texts = entries.map(&:text)
  def note_of(text) = entries.find { |entry| entry.text == text }.note

  test "has the commands of scripts, then the actions, then what was run before" do
    @config.command("Open dashboard") { nil }
    run_command("make")
    assert_equal ["Open dashboard", "Copy"], texts.first(2)
    assert_equal ["Copy output", "make"], texts.last(2)
    assert_equal Obentou::Api::ACTIONS.size + 1, texts.size
    assert_not_include texts, "Command palette"
    assert_equal [nil, "run before"], [note_of("Open dashboard"), note_of("make")]
  end

  test "shows all keys of an action" do
    @config.bindings.clear
    @config.bind("ctrl+plus", :increase_font_size)
    @config.bind("ctrl+shift+=", "increase_font_size")
    assert_equal ["ctrl+plus, ctrl+shift+=", nil], [note_of("Increase font size"), note_of("Copy")]
  end

  test "what was run before is there once, the newest first, on one line" do
    ["one", "two", "", "a\r\nb", "one"].each { |text| run_command(text) }
    assert_equal ["one", "a b", "two"], texts.last(3)
    @terminal.feed("\e[?1049h")
    assert_equal ["one", "a b", "two"], texts.last(3)
  end

  test "looks only at the newest of very many commands" do
    looks = 0
    limit = Obentou::Input::CommandPalette::LOOKS
    @terminal.define_singleton_method(:commands) { Array.new(limit * 2, &:itself) }
    @terminal.define_singleton_method(:text_of) { |command| "run #{command}".tap { looks += 1 } }
    assert_equal ["run #{(limit * 2) - 1}", limit], [entries[-limit].text, looks]
  end

  test "an action runs as with its key, and a script runs its block" do
    @config.command("Open dashboard", &block = proc {})
    @input.command_palette
    type("increase")
    press("return", "\r")
    @input.command_palette
    type("dashboard")
    press("return", "\r")
    assert_equal [:increase_font_size, block], @app.bound
    assert_equal [nil, ""], [@input.dialog, @app.sent]
  end

  test "what was run before is only put at the prompt" do
    run_command("rm -r /tmp/x")
    @input.command_palette
    type("rm -r")
    press("return", "\r")
    assert_equal [[[:paste, "rm -r /tmp/x"]], [], ""], [@app.api.calls, @app.bound, @app.sent]
  end

  test "its key closes it, and it says what it is" do
    @input.command_palette
    assert_match(/\ACommands: /, @input.dialog.bar.first)
    press("ctrl+shift+p", "P")
    assert_nil @input.dialog
    2.times { @input.command_palette }
    assert_equal [nil, ""], [@input.dialog, @app.sent]
  end
end
