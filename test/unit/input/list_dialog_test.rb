# frozen_string_literal: true

require "test_helper"
require_relative "controller_fakes"

# A list to pick from, as the controller shows it.
class ListDialogTest < Test::Unit::TestCase
  KeyPress = Obentou::Input::KeyPress

  setup do
    @config = Obentou::Config.new
    @config.option_as_alt(true)
    @config.bind("ctrl+shift+v", :paste)
    @config.bind("ctrl+shift+q", :quit)
    @config.bind("ctrl+shift+k", :clear)
    @chosen = []
    terminal
  end

  def terminal(rows: 20)
    @terminal = Obentou::Terminal.new(cols: 60, rows:)
    @terminal.set_cell_size(10, 20)
    @app = ControllerFakes::FakeApp.new(@terminal, @config)
    @input = Obentou::Input::Controller.new(@app)
  end

  def press(chord, text = nil, action: :press)
    @input.start_batch
    @input.key(KeyPress.parse(chord), action)
    @input.text(text) if text
    @input.end_batch
  end

  def type(text) = text.each_char { |char| press(char == " " ? "space" : char, char) }

  def choose(texts, title: "Fruits", &block)
    entries = texts.map { |text| Obentou::Input::ListDialog::Entry.new(text:, value: text) }
    @input.choose(entries, title:) { |value| block ? block.call(value) : @chosen << value }
  end

  def bar = @input.dialog&.bar
  def shown = @input.list.map(&:first)
  def marked = @input.list.find { |_, _, kind| kind == :chosen }&.first

  test "shows the entries, and the program gets none of the keys" do
    @terminal.feed("\e[=31u")
    choose(%w[apple banana cherry])
    assert_equal [["apple", nil, :chosen], ["banana", nil, :item], ["cherry", nil, :item]], @input.list
    assert_equal ["Fruits:    3 of 3", 8], bar
    type("an")
    press("f5")
    press("ctrl+c", "c")
    assert_equal [["banana", nil, :chosen]], @input.list
    assert_equal ["Fruits: an   1 of 3", 10], bar
    press("escape", "\e")
    assert_equal [nil, [], [], ""], [@input.dialog, @input.list, @chosen, @app.sent]
  end

  test "return chooses, after the list has closed" do
    dialog = :none
    choose(%w[apple banana]) do |value|
      dialog = @input.dialog
      @chosen << value
    end
    type("b")
    press("return", "\r")
    assert_equal [["banana"], nil, ""], [@chosen, dialog, @app.sent]
    press("return", action: :repeat)
    assert_equal "", @app.sent
  end

  test "a return that is held from before chooses nothing" do
    choose(%w[apple])
    press("return", action: :repeat)
    assert_equal [[], false], [@chosen, @input.dialog.nil?]
  end

  test "a choice can open another list" do
    choose(%w[apple banana]) { |value| choose([value.upcase], title: "Sure") }
    press("return")
    assert_equal [["APPLE"], "Sure:    1 of 1"], [shown, bar.first]
  end

  test "goes up and down, also with a held key, and around at the ends" do
    choose(%w[apple banana cherry])
    places = [["down", :press], ["down", :repeat], ["ctrl+n", :press], ["up", :press], ["ctrl+p", :press],
              ["ctrl+p", :repeat]].map do |chord, action|
      press(chord, action:)
      marked
    end
    assert_equal %w[banana cherry apple cherry banana apple], places
  end

  test "shows ten entries, and scrolls with the chosen one" do
    choose((1..25).map(&:to_s))
    assert_equal ("1".."10").to_a, shown
    9.times { press("down") }
    assert_equal ["10", ("1".."10").to_a], [marked, shown]
    press("down")
    assert_equal ["11", ("2".."11").to_a], [marked, shown]
    press("up")
    assert_equal ["10", ("2".."11").to_a], [marked, shown]
    press("pagedown")
    assert_equal "20", marked
    2.times { press("pagedown") }
    assert_equal ["25", ("16".."25").to_a], [marked, shown]
    press("down")
    assert_equal ["1", ("1".."10").to_a], [marked, shown]
    press("up")
    2.times { press("pageup") }
    assert_equal "5", marked
    press("pageup")
    assert_equal "1", marked
  end

  test "shows fewer entries on a small screen, and one more row is the bar" do
    terminal(rows: 4)
    choose((1..9).map(&:to_s))
    assert_equal %w[1 2 3], shown
    press("pagedown")
    assert_equal "4", marked
    @terminal.resize(60, 20)
    assert_equal ("1".."9").to_a, shown
    @terminal.resize(60, 3)
    assert_equal ["4", 2], [marked, shown.size]
  end

  test "a screen with one row still has the bar" do
    terminal(rows: 1)
    choose(%w[apple banana])
    %w[down pagedown pageup down].each { |chord| press(chord) }
    assert_equal [[], "Fruits:    2 of 2"], [@input.list, bar.first]
    press("return")
    assert_equal ["banana"], @chosen
  end

  test "says that nothing was found, and then return does nothing" do
    choose(%w[apple])
    type("xy")
    %w[return down up pagedown pageup].each { |chord| press(chord) }
    assert_equal [[], ["Fruits: xy   no match", 10], []], [@input.list, bar, @chosen]
    press("backspace")
    assert_equal "Fruits: x   no match", bar.first
    press("ctrl+u", "u")
    assert_equal [["apple"], "Fruits:    1 of 1"], [shown, bar.first]
  end

  test "another query chooses the best match again" do
    choose(["x scan", "sxcxaxn", "scan x"])
    2.times { press("down") }
    type("sc")
    assert_equal [["x scan", "scan x", "sxcxaxn"], "x scan"], [shown, marked]
  end

  test "pasting and an input method write into the query" do
    choose(["弁当", "from the clipboard"])
    @input.preedit = "べん"
    press("return")
    @input.preedit = ""
    @input.text("弁")
    assert_equal [["弁当"], 10], [shown, bar[1]]
    press("ctrl+u")
    press("ctrl+shift+v")
    assert_equal ["from the clipboard"], shown
    assert_empty @app.sent
  end

  test "other bindings wait, except the one that quits" do
    choose(%w[apple])
    press("ctrl+shift+k")
    press("ctrl+shift+q")
    assert_equal [:quit], @app.bound
  end

  # Ctrl+Shift+R reloads the configuration on Linux.
  test "keys with Ctrl and Shift are other chords than those with Ctrl alone, in the search too" do
    choose(%w[apple banana])
    type("an")
    press("ctrl+shift+u")
    assert_equal "Fruits: an   1 of 2", bar.first
    @input.search
    type("an")
    press("ctrl+shift+r")
    press("ctrl+shift+u")
    assert_match(/\AFind: an\b/, bar.first)
    press("ctrl+r")
    press("ctrl+u")
    assert_equal ["Find regexp: ", 13], bar
  end

  test "a long or dirty text is cut and cleaned" do
    choose(["a\e[31m\nb", "x" * 5000, "\xFFz"], title: "A\nB")
    assert_equal ["a [31m b", 300, "\uFFFDz"], [shown[0], shown[1].length, shown[2]]
    assert_equal "A B:    3 of 3", bar.first
    press("return")
    assert_equal ["a\e[31m\nb"], @chosen
  end

  test "looks for the matches only when the query changes" do
    choose(%w[apple banana])
    searches = 0
    fuzzy = @input.dialog.instance_variable_get(:@fuzzy)
    fuzzy.define_singleton_method(:search) { |query| super(query).tap { searches += 1 } }
    3.times { [@input.list, bar] }
    press("down")
    assert_equal 0, searches
    type("a")
    3.times { [@input.list, bar] }
    assert_equal 1, searches
  end

  data("the search" => :search, "a question" => :question, "a list" => :list)
  test "escape closes, whatever it is bound to:" do |kind|
    %i[paste quit search clear].each do |action|
      @config.bind("escape", action)
      case kind
      when :search then @input.search
      when :question then @input.ask(:quit, "Sure?") { flunk }
      else choose(%w[apple])
      end
      press("escape")
      assert_nil @input.dialog, action.to_s
    end
    assert_empty @app.bound
  end
end
