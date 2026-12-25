# frozen_string_literal: true

require "test_helper"
require_relative "controller_fakes"

# What takes the keyboard away from the program: the search, the hints and questions.
class DialogsTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress

  setup do
    @config = Obentou::Config.new
    @config.option_as_alt(true)
    @config.bind("ctrl+shift+f", :search)
    @config.bind("ctrl+shift+q", :quit)
    @config.bind("ctrl+shift+v", :paste)
    @config.bind("ctrl+shift+k", :clear)
    terminal("one bento\r\ntwo\r\nthree bento\r\nfour\r\nfive")
  end

  def terminal(text, cols: 60, rows: 3)
    @terminal = Obentou::Terminal.new(cols:, rows:)
    @terminal.set_cell_size(10, 20)
    @terminal.feed(text)
    @app = ControllerFakes::FakeApp.new(@terminal, @config)
    @input = Obentou::Input::Controller.new(@app)
  end

  def press(chord, text = nil, action: :press)
    @input.start_batch
    @input.key(KeyPress.parse(chord), action)
    @input.text(text) if text
    @input.end_batch
    finish
  end

  def type(text)
    text.each_char { |char| press(char == " " ? "space" : char, char) }
  end

  def finish
    1000.times { @input.dialog&.waiting? ? @input.step : break }
  end

  def search(text = "")
    @input.search
    type(text)
    finish
  end

  def paste(text)
    @app.clipboard = text
    press("ctrl+shift+v")
  end

  def bar = @input.dialog&.bar

  # -- Search

  test "a search shows what is typed, and the program gets nothing" do
    [0, 31].each do |flags|
      @terminal.feed("\e[=#{flags}u")
      search("bento")
      press("up")
      press("ctrl+c", "c")
      press("f5")
      assert_equal 11, bar[1]
      assert_match(/\AFind: bento/, bar[0])
      press("escape")
      assert_nil @input.dialog
      press("escape", action: :repeat)
      press("escape", action: :release)
      assert_empty @app.sent
    end
  end

  test "goes to older and newer matches, and says when it went around" do
    search("bento")
    assert_equal [2, 6], @input.dialog.current
    press("return")
    assert_equal [0, 4], @input.dialog.current
    assert_equal 0, @terminal.screen.viewport_top
    assert_not_match(/went on/, bar[0])
    press("up")
    assert_equal [2, 6], @input.dialog.current
    assert_match(/went on from the end/, bar[0])
    press("down")
    assert_equal [0, 4], @input.dialog.current
    assert_match(/went on from the start/, bar[0])
    press("shift+return")
    assert_equal [2, 6], @input.dialog.current
    press("ctrl+shift+f")
    assert_equal [0, 4], @input.dialog.current
  end

  test "closing keeps the position, and the next search offers the last text" do
    search("bento")
    press("return")
    press("escape")
    assert_equal 0, @terminal.screen.viewport_top
    search
    assert_match(/\AFind: bento/, bar[0])
    assert_not_nil @input.dialog.current
    type("two")
    assert_match(/\AFind: two\b/, bar[0])
    press("escape")
    search
    press("backspace")
    assert_equal ["Find: ", 6], bar
  end

  test "says that there is no match, and why" do
    search("sushi")
    assert_match(/\AFind: sushi +no match\z/, bar[0])
    press("ctrl+r")
    assert_match(/\AFind regexp: sushi +no match\z/, bar[0])
    type("(")
    assert_match(/\AFind regexp: sushi\( +end pattern/, bar[0])
    press("backspace")
    4.times { press("backspace") }
    assert_match(/\AFind regexp: s\z/, bar[0].sub(/ +no match\z/, ""))
    press("ctrl+u")
    type("t.o")
    assert_equal [1, 0], @input.dialog.current
  end

  test "removes whole characters" do
    search("ae\u0301")
    press("backspace")
    assert_match(/\AFind: a\b/, bar[0])
    type("弁")
    assert_equal 9, bar[1]
  end

  # Two of these letters are a flag, counted from the start.
  test "removes only the letter after a flag" do
    search
    paste("🇦🇧🇨")
    press("backspace")
    assert_equal "Find: 🇦🇧", bar[0][/\A\S+ \S+/]
    press("backspace")
    press("backspace")
    assert_equal ["Find: ", 6], bar
  end

  data("a family" => ["👨\u200D👩\u200D👧", 5], "a flag" => ["🇦🇧", 2], "an accent" => ["e\u0301", 2])
  test "long text ends with a whole character" do |(character, size)|
    search
    paste(("y" * (300 - size)) + character)
    assert_equal character, bar[0][/y([^y ]+)/, 1]
    press("ctrl+u")
    paste("#{"y" * (301 - size)}#{character}y")
    assert_match(/\AFind: y{#{301 - size}}(?: |\z)/, bar[0])
  end

  test "pasted text is one short line" do
    search
    @app.clipboard = "ben\nto\e[1m\u0085x\r\n"
    press("ctrl+shift+v")
    assert_match(/\AFind: ben to \[1m x(?: +no match)?\z/, bar[0])
    press("ctrl+u")
    @app.clipboard = "y" * 10_000
    press("ctrl+shift+v")
    assert_equal 300, bar[0].count("y")
    type("z")
    assert_equal 0, bar[0].count("z")
    @app.clipboard = "a\xFF"
    press("ctrl+u")
    press("ctrl+shift+v")
    assert_true bar[0].valid_encoding?
    assert_empty @app.sent
  end

  test "a file that is dropped goes to the dialog, which shows it at once" do
    search
    frames = []
    input = @input
    @app.define_singleton_method(:redraw) { frames << input.dialog&.bar&.first }
    @input.drop("/tmp/a b.png")
    assert_equal 1, frames.size
    assert_match(%r{\AFind: /tmp/a b\.png\b}, frames.last)
    assert_empty @app.api.calls
    press("escape")
    @input.drop("/tmp/a b.png")
    assert_equal [[:paste_path, "/tmp/a b.png"]], @app.api.calls
  end

  test "an input method writes into the search" do
    terminal("弁当")
    search
    press("k")
    @input.preedit = "べん"
    press("return")
    assert_not_nil @input.dialog
    @input.preedit = ""
    @input.text("弁当")
    finish
    assert_equal [0, 0], @input.dialog.current
  end

  test "other bindings wait, except the one that quits" do
    search("a")
    press("ctrl+shift+k")
    assert_empty @app.bound
    press("ctrl+shift+q")
    press("ctrl+shift+q", action: :repeat)
    assert_equal [:quit], @app.bound
  end

  test "highlights are computed again only when something has changed" do
    search("bento")
    first = @input.highlights(1)
    assert_equal [[0, 6, 5, :current]], first
    assert_same first, @input.highlights(1)
    @terminal.feed("\r\nbento")
    assert_equal [[2, 0, 5, :match]], @input.highlights(2)
  end

  test "a match is not left under the bar" do
    terminal((["x"] * 20).insert(10, "bento").join("\r\n"), rows: 5)
    @terminal.screen.scroll_viewport(20)
    @terminal.screen.scroll_viewport(-6) # The match is in the last visible row.
    search("bento")
    row = @input.dialog.current[0] - @terminal.screen.viewport_top
    assert_operator row, :<, 4
  end

  test "says when the bar covers the match, because nothing is below it" do
    terminal("a\r\nb\r\nbento")
    search("bento")
    assert_match(/\AFind: bento +in the last line, under this bar\z/, bar[0])
  end

  test "the search goes on when a program changes the screen" do
    search("bento")
    @terminal.feed("\e[?1049h\e[Hbento")
    @input.step
    finish
    assert_equal [[0, 0, 5, :current]], @input.highlights(1)
  end

  test "the mouse belongs to the terminal while a dialog is open" do
    @terminal.feed("\e[?1000h\e[?1006h")
    search("a")
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.mouse_up(:left, 5, 5, 0)
    @input.mouse_down(:middle, 5, 5, 1, 0)
    assert_empty @app.sent
    assert_match(/afrom the clipboard/, bar[0])
  end

  # -- Hints

  test "a label opens a link and copies the rest" do
    terminal("https://e.com/a\r\nlib/a.rb:12")
    @input.hints
    assert_equal [[1, 0, "a", :hint], [0, 0, "s", :hint]], @input.labels
    press("a", "a")
    assert_equal [[:copy, "lib/a.rb:12"]], @app.api.calls
    assert_nil @input.dialog
    press("a", "a", action: :repeat)
    @input.hints
    press("s", "s")
    assert_equal "https://e.com/a", @app.api.calls.last
    assert_empty @app.sent
  end

  test "a pattern of the configuration runs its block, or is copied" do
    seen = []
    @config.hint(/BUG-\d+/) { |terminal, text| seen << [terminal, text] }
    @config.hint(/x+/)
    terminal("BUG-12\r\nxxx")
    @input.hints
    press("s")
    assert_equal [[@app.api, "BUG-12"]], seen
    @input.hints
    press("a")
    assert_equal [[:copy, "xxx"]], @app.api.calls
  end

  test "typed letters leave fewer labels, and backspace brings them back" do
    terminal((1..12).map { |number| "a/#{number}x" }.join(" "), cols: 100)
    @input.hints
    all = @input.labels
    long = all.map { |label| label[2] }.find { |label| label.length == 2 }
    press(long[0], long[0])
    assert_operator @input.labels.size, :<, all.size
    press("backspace")
    assert_equal all, @input.labels
    press("ctrl+#{long[0]}")
    assert_equal all, @input.labels
    press("escape")
    assert_empty @input.labels
  end

  test "nothing opens when there is nothing to choose" do
    terminal("nothing here")
    @input.hints
    assert_nil @input.dialog
    type("a")
    assert_equal "a", @app.sent
  end

  data("scrolls" => proc { feed("\r\nmore") }, "is scrolled" => proc { screen.scroll_viewport(1) },
       "has another size" => proc { resize(50, 3) }, "is another one" => proc { feed("\e[?1049h") })
  test "the hints close when the screen" do |change|
    terminal("1\r\n2\r\n3\r\n4\r\na/b")
    @input.hints
    assert_not_nil @input.dialog
    @terminal.instance_eval(&change)
    @input.step
    assert_nil @input.dialog
  end

  test "labels are chosen by the place of a key without Latin letters" do
    terminal("a/b")
    @input.hints
    @input.key(KeyPress.from_sdl("ф".ord, 0, 4))
    assert_equal [[:copy, "a/b"]], @app.api.calls
  end

  # -- Questions

  def ask(kind = :paste)
    @answers = []
    @input.ask(kind, "Sure?") { @answers << kind }
  end

  test "return says yes and escape says no" do
    ask
    assert_equal ["Sure?", nil], bar
    type("yes")
    press("return")
    assert_equal [:paste], @answers
    assert_nil @input.dialog
    ask
    press("escape")
    assert_equal [[], nil], [@answers, @input.dialog]
    assert_empty @app.sent
  end

  # The key that closes a question can still be held.
  test "a held return is no answer, and does not go to the program after one" do
    press("return")
    @app.sent.clear
    ask
    press("return", action: :repeat)
    assert_empty @answers
    press("return")
    press("return", action: :repeat)
    assert_equal [[:paste], ""], [@answers, @app.sent]
    press("return")
    assert_equal "\r", @app.sent
  end

  test "knows what it asks" do
    ask(:quit)
    assert_equal [true, false], [@input.asks?(:quit), @input.asks?(:paste)]
    press("escape")
    assert_false @input.asks?(:quit)
  end

  test "the program learns that the keys are up when something else takes them" do
    @terminal.feed("\e[=31u")
    @input.key(KeyPress.parse("up"))
    @app.sent.clear
    ask
    assert_equal "\e[1;1:3A", @app.sent
    press("up", action: :release)
    assert_equal "\e[1;1:3A", @app.sent
  end
end

# The bar and the list of a dialog hide the text of some rows from the mouse.
class CoveredRowsTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress
  LINK_MODIFIER = Obentou::Platform.macos? ? KeyPress::SUPER : KeyPress::CTRL

  setup do
    @terminal = Obentou::Terminal.new(cols: 30, rows: 6)
    @terminal.set_cell_size(10, 20)
    @terminal.feed("zero\r\none\r\ntwo\r\nthree\r\nhttps://e.com/list\r\nhttps://e.com/bar")
    config = Obentou::Config.new
    config.copy_on_select(true)
    @app = ControllerFakes::FakeApp.new(@terminal, config)
    @input = Obentou::Input::Controller.new(@app)
  end

  # The entries are in the rows 3 and 4, and the bar is in the row 5.
  def open_list(size = 2)
    entries = Array.new(size) { |index| Obentou::Input::ListDialog::Entry.new(text: "entry #{index}", value: index) }
    @input.choose(entries, title: "Choose") { nil }
  end

  def down(row, column: 1, clicks: 1, modifiers: 0, button: :left)
    @input.mouse_down(button, (column * 10) + 5, (row * 20) + 5, clicks, modifiers)
  end

  def move(row, column = 1) = @input.mouse_move((column * 10) + 5, (row * 20) + 5, 0)
  def up(row, column = 1) = @input.mouse_up(:left, (column * 10) + 5, (row * 20) + 5, 0)
  def selected = @input.selection&.text

  data("the first entry" => 3, "the last entry" => 4, "the bar" => 5)
  test "a click does nothing to the text under" do |row|
    open_list
    down(row, modifiers: LINK_MODIFIER)
    up(row)
    down(row, clicks: 2)
    up(row)
    assert_equal [nil, [], ""], [selected, @app.api.calls, @app.sent]
  end

  test "a list that has no room for all entries covers every row" do
    open_list(9)
    down(0, clicks: 2)
    assert_nil selected
  end

  test "a bar without a list covers one row" do
    @input.ask(:quit, "Quit?") { nil }
    down(5, clicks: 2)
    assert_nil selected
    down(4, clicks: 2)
    assert_equal "https://e.com/list", selected
  end

  test "a press on a covered row leaves the selection as it is, also when the mouse goes on" do
    down(0, clicks: 2)
    up(0)
    @app.api.calls.clear
    open_list
    down(4)
    move(1)
    @input.wheel(1, 0)
    up(1)
    assert_equal ["zero", []], [selected, @app.api.calls]
  end

  test "a press on a covered row does nothing after the dialog is closed" do
    @terminal.feed("\e[?1002h\e[?1006h")
    open_list
    down(4)
    @input.key(KeyPress.parse("escape"))
    assert_nil @input.dialog
    move(1)
    up(1)
    assert_equal [nil, [], ""], [selected, @app.api.calls, @app.sent]
    down(4)
    assert_equal "\e[<0;2;5M", @app.sent
  end

  test "the middle button pastes into the dialog from every row" do
    open_list
    [0, 4, 5].each { |row| down(row, button: :middle) }
    assert_equal 3, @input.dialog.query.scan("from the clipboard").size
    assert_empty @app.sent
  end

  test "the rows above the list can be selected, and a drag goes on over it" do
    open_list
    down(2, clicks: 2)
    up(2)
    assert_equal ["two", [:copy]], [selected, @app.api.calls]
    down(2, column: 0)
    move(4, 4)
    up(4, 4)
    assert_equal "two\nthree\nhttps", selected
  end

  def offset = @terminal.screen.scroll_offset
  def chosen = @input.list.find { |_, _, kind| kind == :chosen }.first

  test "the wheel moves the list under the mouse, and not the history" do
    @terminal.feed("\r\n" * 20)
    open_list(9) # In the rows 0 to 4.
    move(4)
    redraws = 0
    @app.define_singleton_method(:redraw) { redraws += 1 }
    places = [-1, -0.5, -0.25, 0.25, -5, 2, 5].map do |up|
      @input.wheel(up, 0)
      [chosen, redraws, offset]
    end
    assert_equal [["entry 3", 1, 0], ["entry 4", 2, 0], ["entry 5", 3, 0], ["entry 5", 3, 0], ["entry 8", 4, 0],
                  ["entry 2", 5, 0], ["entry 0", 6, 0]], places
  end

  test "elsewhere the wheel scrolls the history while a list is open" do
    @terminal.feed("\r\n" * 20)
    open_list
    @input.wheel(1, 0) # The mouse has never moved.
    [2, 5].each do |row|
      move(row)
      @input.wheel(1, 0)
    end
    assert_equal ["entry 0", 9], [chosen, offset]
    move(4)
    @input.wheel(-1, 0)
    assert_equal ["entry 1", 9], [chosen, offset]
    @input.ask(:quit, "Quit?") { nil }
    @input.wheel(-1, 0)
    assert_equal 6, offset
  end

  test "the wheel over a list without entries scrolls the history" do
    @terminal.feed("\r\n" * 20)
    open_list
    @input.text("x")
    move(4)
    @input.wheel(1, 0)
    assert_equal 3, offset
  end

  test "labels cover nothing" do
    @input.hints
    down(5, modifiers: LINK_MODIFIER)
    down(5, clicks: 2)
    assert_equal ["https://e.com/bar", ["https://e.com/bar"]], [selected, @app.api.calls]
  end
end

# The mouse can select text while a dialog is open.
class CopyInDialogTest < Test::Unit::TestCase
  setup do
    @terminal = Obentou::Terminal.new(cols: 30, rows: 3)
    @terminal.set_cell_size(10, 20)
    @terminal.feed("bento rice\e[?1000h\e[=31u")
    @config = Obentou::Config.new
    @app = ControllerFakes::FakeApp.new(@terminal, @config)
    @input = Obentou::Input::Controller.new(@app)
  end

  def press(chord, text, action = :press)
    @input.start_batch
    @input.key(Obentou::Input::KeyPress.parse(chord), action)
    @input.text(text) if text
    @input.end_batch
  end

  data("the search" => lambda(&:search),
       "a list" => ->(input) { input.choose([], title: "Fruits") { nil } },
       "a question" => ->(input) { input.ask(:quit, "Quit?") { nil } })
  test "the key that copies does so, and nothing else, in" do |open_dialog|
    @config.bind("ctrl+shift+c", :copy)
    open_dialog.call(@input)
    @input.mouse_down(:left, 5, 5, 2, 0)
    @input.mouse_up(:left, 5, 5, 0)
    before = @input.dialog.bar
    press("ctrl+shift+c", "C")
    press("ctrl+shift+c", nil, :release)
    assert_equal [[:copy], before, "bento", ""], [@app.bound, @input.dialog.bar, @input.selection.text, @app.sent]
  end

  test "without a selection, the key is one for the dialog" do
    @config.bind("c", :copy)
    @input.search
    @input.mouse_down(:left, 5, 5, 1, 0)
    @input.mouse_up(:left, 5, 5, 0)
    "cop".each_char { |char| press(char, char) }
    assert_equal [[], ""], [@app.bound, @app.sent]
    assert_match(/\AFind: cop\b/, @input.dialog.bar.first)
  end
end
