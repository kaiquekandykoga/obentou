# frozen_string_literal: true

require "test_helper"

class ControllerTest < Test::Unit::TestCase
  class FakeApi
    attr_reader :calls

    def initialize = @calls = []
    def paste = @calls << :paste
    def copy = @calls << :copy
    def open_link(link) = @calls << link
  end

  class FakeApp
    attr_reader :terminal, :config, :api, :sent, :bound

    def initialize(terminal, config)
      @terminal = terminal
      @config = config
      @api = FakeApi.new
      @sent = +""
      @bound = []
    end

    def send_bytes(bytes) = @sent << bytes
    def redraw = nil
    def binding?(press) = !@config.binding_for(press).nil?
    def run_binding(press) = @bound << @config.binding_for(press)
  end

  KeyPress = Obentou::Input::KeyPress

  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 4)
    @terminal.set_cell_size(10, 20)
    @config = Obentou::Config.new
    @config.option_as_alt(true)
    build
  end

  def build
    @app = FakeApp.new(@terminal, @config)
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

  test "keypad keys send their text once and can be bound" do
    @config.bind("ctrl+minus", :decrease_font_size)
    @input.key(KeyPress.from_sdl((1 << 30) | 93, 0))
    @input.text("5")
    @input.key(KeyPress.from_sdl((1 << 30) | 93, 0x100))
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
end
