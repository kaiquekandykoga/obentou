# frozen_string_literal: true

require "test_helper"
require_relative "controller_fakes"

class ControllerTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress
  NUM_LOCK = 0x1000

  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 4)
    @terminal.set_cell_size(10, 20)
    @config = Obentou::Config.new
    @config.option_as_alt(true)
    build
  end

  def build
    @app = ControllerFakes::FakeApp.new(@terminal, @config)
    @input = Obentou::Input::Controller.new(@app)
  end

  def link_modifier = Obentou::Platform.macos? ? KeyPress::SUPER : KeyPress::CTRL

  # What SDL reports for a key: the key itself and, often, its text.
  def type(chord, text = nil)
    @input.key(KeyPress.parse(chord))
    @input.text(text) if text
  end

  test "sends a character once" do
    type("a", "a")
    type("shift+a", "A")
    type("space", " ")
    assert_equal "aA ", @app.sent
  end

  test "ignores the text of a key that was already sent" do
    type("ctrl+c", "c")
    type("alt+b", "∫")
    type("x", "x")
    assert_equal "\x03\ebx", @app.sent
  end

  test "only ignores text that arrives together with the key" do
    @input.start_batch
    type("return")
    @input.start_batch
    @input.text("5")
    type("ctrl+c", "c")
    assert_equal "\r5\x03", @app.sent
  end

  # Shift is pressed before a click that extends, and Ctrl before a shortcut.
  test "a modifier alone changes nothing" do
    @terminal.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @terminal.screen.scroll_viewport(2)
    @input.mouse_down(:left, 5, 5, 2, 0)
    [224, 225, 57, 83].each { |scancode| @input.key(KeyPress.from_sdl((1 << 30) | scancode, 0x41)) }
    assert_not_nil @input.selection
    assert_equal 2, @terminal.screen.scroll_offset
    assert_empty @app.sent
  end

  test "a modifier leaves the text of the key before it alone" do
    @input.key(KeyPress.parse("ctrl+c"))
    @input.key(KeyPress.from_sdl((1 << 30) | 225, 1))
    @input.text("c")
    assert_equal "\x03", @app.sent
  end

  test "keypad keys send their text once and can be bound" do
    @config.bind("ctrl+minus", :decrease_font_size)
    @input.key(KeyPress.from_sdl((1 << 30) | 93, NUM_LOCK))
    @input.text("5")
    @input.key(KeyPress.from_sdl((1 << 30) | 93, NUM_LOCK | 0x100))
    @input.text("5")
    @input.key(KeyPress.from_sdl((1 << 30) | 86, 0x40))
    assert_equal "5\e5", @app.sent
    assert_equal [:decrease_font_size], @app.bound
  end

  test "a binding hides the key from the program" do
    @config.bind("ctrl+shift+c", :copy)
    type("ctrl+shift+c", "C")
    assert_equal [:copy], @app.bound
    assert_empty @app.sent
  end

  test "composes text with an input method" do
    type("k")
    @input.preedit = "k"
    type("a")
    @input.preedit = "か"
    type("return")
    @input.preedit = ""
    @input.text("か")
    assert_equal "か", @app.sent
    assert_nil @input.preedit
  end

  test "typing goes back to the end of the screen" do
    @terminal.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @terminal.screen.scroll_viewport(2)
    type("a", "a")
    assert_equal 0, @terminal.screen.scroll_offset
  end

  test "selects with the mouse" do
    @config.copy_on_select(true)
    @terminal.feed("hello world")
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.mouse_move(45, 5, 0)
    @input.mouse_up(:left, 45, 5, 0)
    assert_equal "hello", @input.selection.text
    assert_equal [:copy], @app.api.calls
    @input.mouse_down(:left, 75, 5, 2, 0)
    assert_equal "world", @input.selection.text
  end

  data("the alternate screen" => "\e[?1049h", "a reset" => "\ec")
  test "the selection stays behind when the screen changes" do |sequence|
    @config.copy_on_select(true)
    @terminal.feed("hello world")
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.mouse_move(45, 5, 0)
    assert_not_nil @input.selection
    @terminal.feed(sequence)
    assert_nil @input.selection
    @input.mouse_move(65, 5, 0)
    @input.mouse_up(:left, 65, 5, 0)
    assert_nil @input.selection
    assert_empty @app.api.calls
  end

  test "gives the mouse to programs that want it unless shift is held" do
    @terminal.feed("\e[?1000h\e[?1006h")
    @input.mouse_down(:left, 15, 25, 1, 0)
    assert_equal "\e[<0;2;2M", @app.sent
    @input.mouse_down(:left, 15, 25, 1, KeyPress::SHIFT)
    assert_not_nil @input.selection
  end

  test "never reports a press that opened a link" do
    @terminal.feed("\e[?1002h\e[?1006hhttps://a.b/c")
    @input.mouse_down(:left, 15, 5, 1, link_modifier)
    @input.mouse_move(25, 25, 0)
    @input.mouse_up(:left, 25, 25, 0)
    assert_empty @app.sent
  end

  test "a press that opened a link does not change the selection" do
    @terminal.feed("https://a.b/c")
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.mouse_move(45, 5, 0)
    @input.mouse_up(:left, 45, 5, 0)
    @input.mouse_down(:left, 15, 5, 1, link_modifier)
    @input.mouse_move(75, 5, 0)
    assert_equal "https", @input.selection.text
  end

  test "a selection that started with shift goes on without it" do
    @config.copy_on_select(true)
    @terminal.feed("\e[?1002h\e[?1006hhello")
    @input.mouse_down(:left, 5, 5, 1, KeyPress::SHIFT)
    @input.mouse_move(15, 5, KeyPress::SHIFT)
    @input.mouse_move(25, 5, 0)
    @input.mouse_up(:left, 25, 5, 0)
    assert_empty @app.sent
    assert_equal "hel", @input.selection.text
    assert_equal [:copy], @app.api.calls
  end

  test "a press that was reported stays with the program" do
    @config.copy_on_select(true)
    @terminal.feed("\e[?1002h\e[?1006hhello")
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.mouse_move(15, 5, KeyPress::SHIFT)
    @input.mouse_up(:left, 15, 5, KeyPress::SHIFT)
    assert_equal "\e[<0;1;1M\e[<36;2;1M\e[<4;2;1m", @app.sent
    assert_empty @app.api.calls
  end

  test "remembers every button that is held" do
    @terminal.feed("\e[?1002h\e[?1006hhello")
    @input.mouse_down(:left, 5, 5, 1, KeyPress::SHIFT)
    @input.mouse_down(:right, 5, 5, 1, 0)
    @input.mouse_up(:right, 5, 5, 0)
    @input.mouse_move(15, 5, 0)
    assert_equal "\e[<2;1;1M\e[<2;1;1m", @app.sent
    assert_equal "he", @input.selection.text
  end

  test "the wheel scrolls the history, and moves the cursor of full screen programs" do
    @terminal.feed((1..20).to_a.join("\r\n"))
    @input.wheel(0.2, 0)
    assert_equal 0, @terminal.screen.scroll_offset
    @input.wheel(0.2, 0)
    assert_equal 1, @terminal.screen.scroll_offset
    @terminal.feed("\e[?1049h")
    @input.wheel(-1, 0)
    assert_equal "\e[B" * 3, @app.sent
  end

  test "the wheel sends one report for a step to programs that want the mouse" do
    @terminal.feed("\e[?1000h\e[?1006h")
    @input.wheel(1, 0)
    assert_equal "\e[<64;1;1M", @app.sent
    @app.sent.clear
    @input.wheel(-0.5, 0)
    assert_empty @app.sent
    @input.wheel(-0.5, 0)
    assert_equal "\e[<65;1;1M", @app.sent
    @app.sent.clear
    @input.wheel(-2, 0)
    assert_equal "\e[<65;1;1M" * 2, @app.sent
  end

  test "scrolling while a selection is dragged extends it to the text under the mouse" do
    @config.copy_on_select(true)
    @terminal.feed((1..20).to_a.join("\r\n"))
    @input.mouse_down(:left, 15, 65, 1, 0) # The second cell of "20".
    @input.wheel(1, 0)
    assert_equal "7\n18\n19\n20", @input.selection.text
    @input.wheel(-1, 0)
    assert_equal "0", @input.selection.text
    @input.mouse_up(:left, 15, 65, 0)
    @input.wheel(1, 0)
    assert_equal "0", @input.selection.text
  end

  test "a wheel that cannot scroll any more does not turn a click into a selection" do
    @terminal.feed("hello")
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.wheel(1, 0)
    assert_true @input.selection.empty?
  end

  test "a key that scrolls extends the selection that is dragged" do
    @terminal.feed((1..20).to_a.join("\r\n"))
    screen = @terminal.screen
    @app.define_singleton_method(:run_binding) { |_| screen.scroll_viewport(1) }
    @input.mouse_down(:left, 15, 65, 1, 0)
    type("shift+pageup")
    assert_equal "9\n20", @input.selection.text
  end

  test "the mouse belongs to the terminal while it shows the history" do
    @terminal.feed("\e[?1003h\e[?1006h#{(1..20).to_a.join("\r\n")}")
    @terminal.screen.scroll_viewport(2)
    @input.mouse_down(:left, 5, 5, 2, 0)
    @input.mouse_up(:left, 5, 5, 0)
    @input.mouse_move(15, 25, 0)
    @input.wheel(1, 0)
    assert_equal "15", @input.selection.text
    assert_equal 5, @terminal.screen.scroll_offset
    assert_empty @app.sent
    @input.wheel(-2, 0)
    @input.wheel(-1, 0)
    assert_equal "\e[<65;2;2M", @app.sent
  end

  test "a button that a program knows is released at the row of its screen" do
    @terminal.feed("\e[?1002h\e[?1006h#{(1..20).to_a.join("\r\n")}")
    @input.mouse_down(:left, 5, 65, 1, 0)
    @terminal.screen.scroll_viewport(2)
    @app.sent.clear
    @input.mouse_move(15, 65, 0)
    @input.mouse_up(:left, 15, 25, 0)
    assert_equal "\e[<32;2;2M\e[<0;2;1m", @app.sent
  end

  test "a click tells where the mouse is" do
    @terminal.feed("\e[?1000h\e[?1006h")
    @input.mouse_down(:left, 25, 25, 1, 0)
    @app.sent.clear
    @input.wheel(1, 0)
    @input.mouse_up(:left, 45, 45, 0)
    @input.wheel(1, 0)
    assert_equal "\e[<64;3;2M\e[<0;5;3m\e[<64;5;3M", @app.sent
  end

  test "a movement inside the cell of a click selects nothing, but there and back does" do
    @terminal.feed("hello")
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.mouse_move(6, 6, 0)
    assert_true @input.selection.empty?
    @input.mouse_move(25, 5, 0)
    @input.mouse_move(5, 5, 0)
    assert_equal "h", @input.selection.text
  end

  test "return follows the newline mode of the terminal" do
    @terminal.feed("\e[20h")
    type("return")
    @terminal.feed("\e[20l")
    type("return")
    assert_equal "\r\n\r", @app.sent
  end

  test "opens a link with the modifier of the platform" do
    @terminal.feed("https://a.b/c")
    @input.mouse_down(:left, 15, 5, 1, link_modifier)
    assert_equal ["https://a.b/c"], @app.api.calls
  end

  # On Linux and BSD, the right Alt is AltGr on many keyboards.
  data(
    "a German @" => ["q", 0x200, "@", "@"], "a Polish ą" => ["a", 0x200, "ą", "ą"],
    "a US keyboard" => ["q", 0x200, "q", "\eq"], "with Shift" => ["7", 0x201, "&", "\e&"],
    "with Caps Lock" => ["q", 0x200, "Q", "\eq"], "no text" => ["q", 0x200, nil, "\eq"]
  )
  test "the right Alt chooses a character when the keyboard has one" do |(key, state, text, sent)|
    @input.start_batch
    @input.key(KeyPress.from_sdl(key.ord, state, platform: :linux))
    @input.text(text) if text
    @input.end_batch
    type("x", "x")
    assert_equal "#{sent}x", @app.sent
  end

  test "keys that arrive together keep their order" do
    2.times { @input.key(KeyPress.from_sdl("b".ord, 0x200, platform: :linux)) }
    type("return")
    @input.end_batch
    assert_equal "\eb\eb\r", @app.sent
  end

  test "the right Alt works in bindings" do
    @config.bind("alt+q", :copy)
    @input.key(KeyPress.from_sdl("q".ord, 0x200, platform: :linux))
    @input.text("@")
    @input.end_batch
    assert_equal [:copy], @app.bound
    assert_empty @app.sent
  end

  test "composing goes back to the end of the screen, where the text appears" do
    @terminal.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @terminal.screen.scroll_viewport(2)
    @input.preedit = ""
    assert_equal 2, @terminal.screen.scroll_offset
    @input.preedit = "か"
    assert_equal 0, @terminal.screen.scroll_offset
  end

  test "a button without a use does not hold up a selection" do
    @terminal.feed("hello")
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.mouse_down(:right, 5, 5, 1, 0)
    @input.mouse_move(25, 5, 0)
    assert_equal "hel", @input.selection.text
  end

  test "never reports a cell outside of a screen that became smaller" do
    @terminal.feed("\e[?1000h\e[?1006h")
    @input.mouse_down(:left, 195, 75, 1, 0)
    @app.sent.clear
    @terminal.resize(10, 2)
    @input.wheel(1, 0)
    assert_equal "\e[<64;10;2M", @app.sent
  end
end

# Keys whose text depends on the keyboard or on an input method.
class ControllerTextTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress

  setup do
    @config = Obentou::Config.new
    @config.option_as_alt(true)
    @app = ControllerFakes::FakeApp.new(Obentou::Terminal.new(cols: 20, rows: 4), @config)
    @input = Obentou::Input::Controller.new(@app)
  end

  # The other half of a key depends on the keyboard, and SDL reports it as text.
  data(
    "a German slash" => ["7", 0x101, "/", "\e/"], "a French digit" => ["&", 0x101, "1", "\e1"],
    "a letter" => ["b", 0x101, "B", "\eB"], "no text" => ["7", 0x101, nil, "\e&"],
    "without Shift" => ["7", 0x100, "7", "\e7"]
  )
  test "alt with shift sends the sign of the keyboard" do |(key, state, text, sent)|
    on_platform(:linux) do
      @input.start_batch
      @input.key(KeyPress.from_sdl(key.ord, state))
      @input.text(text) if text
      @input.end_batch
      assert_equal sent, @app.sent
    end
  end

  # There, Option chooses a character.
  test "alt with shift ignores the text on a Mac" do
    on_platform(:macos) do
      @input.key(KeyPress.from_sdl("7".ord, 0x101))
      @input.text("‡")
      assert_equal "\e&", @app.sent
    end
  end

  # Some input methods report that there is no text to finish after every key.
  test "an input method without text does not double a key" do
    @config.bind("ctrl+x", :copy)
    { "alt+b" => "b", "ctrl+x" => "x", "c" => "c" }.each do |chord, text|
      @input.start_batch
      @input.key(KeyPress.parse(chord))
      @input.preedit = ""
      @input.text(text)
      @input.end_batch
    end
    assert_equal "\ebc", @app.sent
  end

  private

  def on_platform(name)
    platform = Obentou::Platform
    current = platform.current
    platform.instance_variable_set(:@current, name)
    yield
  ensure
    platform.instance_variable_set(:@current, current)
  end
end
