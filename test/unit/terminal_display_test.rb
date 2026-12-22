# frozen_string_literal: true

require "test_helper"

# Text that scripts show arrives between, or even during, the program's output.
class TerminalDisplayTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal(cols: 20) }

  def feed(text) = @terminal.feed(text.b)

  test "shows text inside a sequence of the program" do
    feed("\e[3")
    @terminal.display("hello")
    feed("1mX")
    assert_equal "helloX", screen_text(@terminal)[0]
    assert_equal [nil, 1], [style_at(@terminal, 0, 0).fg, style_at(@terminal, 5, 0).fg]
  end

  test "shows text inside a character of the program" do
    first, *rest = "弁".b.chars
    feed(first)
    @terminal.display("é弁")
    feed(rest.join)
    assert_equal "é弁弁", screen_text(@terminal)[0]
  end

  test "understands sequences and forgets one that is not complete" do
    @terminal.display("\e[31ma\e[0m\e[3")
    @terminal.display("b")
    feed("c")
    assert_equal "abc", screen_text(@terminal)[0]
    assert_equal 1, style_at(@terminal, 0, 0).fg
  end

  test "does not join characters across its borders" do
    feed("🇧")
    @terminal.display("🇷")
    feed("🇷")
    assert_equal "🇧🇷🇷".codepoints, @terminal.screen.lines[0].chars - [Obentou::Line::BLANK]
  end

  test "shows text from a callback while the output of the program is read" do
    @terminal.on_event { |name| @terminal.display("<bell>\e[3") if name == :bell }
    feed("a\ab\e[31mc")
    assert_equal "a<bell>bc", screen_text(@terminal)[0]
    assert_equal [nil, 1], [style_at(@terminal, 7, 0).fg, style_at(@terminal, 8, 0).fg]
  end

  test "leaves the parser of the program untouched when it raises" do
    @terminal.on_event { raise "broken script" }
    feed("\e[3")
    assert_raise(RuntimeError) { @terminal.display("a\a") }
    feed("1mX\e]11;?\a")
    assert_equal "aX", screen_text(@terminal)[0]
    assert_equal 1, style_at(@terminal, 1, 0).fg
    assert_true @replies.end_with?("\a")
  end

  test "answers with the terminator of the text that asked" do
    @terminal.on_event { |name| @terminal.display("\e]11;?\e\\") if name == :title }
    feed("\e]2;x\a\e]11;?\a")
    assert_match(/\A\e\]11;[^\a\e]*\e\\\e\]11;[^\a\e]*\a\z/, @replies)
  end

  test "starts with the default style and gives the style of the program back" do
    feed("\e[31ma")
    @terminal.display("b\e[1mc\e[0m")
    feed("d")
    assert_equal([1, nil, nil, 1], (0..3).map { |x| style_at(@terminal, x, 0).fg })
    assert_equal([false, false, true, false], (0..3).map { |x| style_at(@terminal, x, 0).bold? })
  end

  test "keeps the character sets of the program out of the text and the other way around" do
    feed("\e(0q")
    @terminal.display("lqk\e(B\x0E")
    feed("q")
    assert_equal "─lqk─", screen_text(@terminal)[0]
    feed("\e)0\x0E")
    @terminal.display("q\x0F")
    feed("q")
    assert_equal "─lqk─q─", screen_text(@terminal)[0]
  end

  test "the program repeats its own last character" do
    feed("x")
    @terminal.display("yz")
    feed("\e[2b")
    assert_equal "xyzxx", screen_text(@terminal)[0]
  end

  test "gives the state of the program back when it raises" do
    @terminal.on_event { raise "broken script" }
    feed("\e[31m\e(0")
    assert_raise(RuntimeError) { @terminal.display("\e[32m\e(B\a") }
    feed("q")
    assert_equal "─", screen_text(@terminal)[0]
    assert_equal 1, style_at(@terminal, 0, 0).fg
  end

  test "does not insert or cut the text because the program does" do
    feed("0123456789\r\e[4h\e[?7l")
    @terminal.display("abcdefghijklmnopqrstuvwxyz")
    assert_equal %w[abcdefghijklmnopqrst uvwxyz], screen_text(@terminal).first(2)
    feed("\r_#{"-" * 30}|")
    assert_equal "_#{"-" * 18}|", screen_text(@terminal)[1]
    assert_true @terminal.mode?(:insert)
    assert_false @terminal.mode?(:autowrap)
  end

  test "text can change the modes of the program" do
    @terminal.display("\e[4h\e[?7l")
    assert_true @terminal.mode?(:insert)
    assert_false @terminal.mode?(:autowrap)
  end

  test "a full reset in the text also resets the program" do
    feed("x\e[31m\e(0")
    @terminal.display("\ec")
    feed("\e[2bq")
    assert_equal "q", screen_text(@terminal)[0]
    assert_equal Obentou::Style::DEFAULT, style_at(@terminal, 0, 0)
  end
end
