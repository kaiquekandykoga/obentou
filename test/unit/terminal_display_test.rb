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
end
