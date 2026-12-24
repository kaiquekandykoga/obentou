# frozen_string_literal: true

require "test_helper"

# Prompts at the right and those of continued lines (OSC 133;A;k=...) are printed
# among what the user types, but are no part of it.
class TerminalSecondaryPromptsTest < Test::Unit::TestCase
  include TerminalHelpers

  B = "\e]133;B\a"
  C = "\e]133;C\a"
  RIGHT = "\e]133;A;k=r\a"

  setup { @terminal = build_terminal(cols: 30, rows: 6) }

  def feed(text) = @terminal.feed(text)
  def newest = @terminal.last_command
  def text = @terminal.text_of(newest)
  def prompt = "\e]133;A\a$ #{B}"
  def secondary(text, kind = "s") = "\e]133;A;k=#{kind}\a#{text}#{B}"
  def style(x, y = 0) = style_at(@terminal, x, y)
  def marked(row = 0) = @terminal.screen.lines[row].styles.each_index.select { |x| style(x, row).prompt? }

  # The style of the next character.
  def typed_style
    feed("\e[6;1Hx")
    style(0, 5)
  end

  test "a prompt at the right is no part of what was typed" do
    feed("#{prompt}\e[20C#{secondary("[right]", "r")}\r\e[2Cecho hi\r\n#{C}out\r\n")
    assert_equal "$ echo hi             [right]", screen_text(@terminal)[0]
    assert_equal ["echo hi", "out"], [text, @terminal.output_of(newest)]
    assert_equal (22..28).to_a, marked
  end

  data("s" => "s", "c" => "c")
  test "a prompt of a continued line is no part of what was typed" do |kind|
    "#{prompt}echo 'a\r\n#{secondary("弁e\u0301> ", kind)}b'\r\n#{C}> out\r\n".b.each_char { |byte| feed(byte) }
    assert_equal ["echo 'a b'", "> out"], [text, @terminal.output_of(newest)]
    assert_equal "echo 'a\n弁e\u0301> b'", @terminal.screen.text_between(newest.input, newest.output)
  end

  test "what was typed is known after lines with prompts were rewrapped" do
    feed("#{prompt}\e[20C#{secondary("[right]", "r")}\r\e[2Cecho 'a\r\n#{secondary("quote> ")}b'\r\n#{C}")
    [7, 40, 3, 30].each do |cols|
      @terminal.resize(cols, 6)
      assert_equal "echo 'a b'", text.squeeze(" ")
    end
  end

  test "a secondary prompt changes nothing in the command" do
    feed("#{prompt}a")
    before = [newest.prompt, newest.input, newest.output, newest.finish]
    feed("\r\n#{secondary("> ")}b")
    assert_equal before, [newest.prompt, newest.input, newest.output, newest.finish]
    assert_empty @events
  end

  test "the end of a secondary prompt does not begin the input" do
    feed("\e]133;A\a#{secondary("[right]", "r")}$ ")
    assert_nil newest.input
    feed(B)
    assert_equal [0, 9], newest.input
  end

  data("its end" => "\e]133;B\a", "a prompt" => "\e]133;A\a", "a command" => "\e]133;C\a",
       "the end of a command" => "\e]133;D\a", "a soft reset" => "\e[!p", "a full reset" => "\ec")
  test "a secondary prompt ends with" do |input|
    feed("#{prompt}#{RIGHT}a#{input}")
    assert_same Obentou::Style::DEFAULT, typed_style
  end

  data("a secondary prompt" => "\e]133;A;k=s\a", "an unknown mark" => "\e]133;P;k=i\a", "no attributes" => "\e[m",
       "other attributes" => "\e[1;31m\e[22;39m", "a link" => "\e]8;;http://a.b\a\e]8;;\a",
       "the alignment test" => "\e#8", "restoring no cursor" => "\e8", "restoring a cursor" => "\e7\e8")
  test "a secondary prompt goes on after" do |input|
    feed("#{prompt}#{RIGHT}a#{input}")
    assert_equal Obentou::Style::PROMPT, typed_style.flags
  end

  test "the style that a prompt began with comes back as the same object" do
    feed("\e[1;32mx#{RIGHT}a#{B}y#{RIGHT}b\e[31mc\e[0m#{B}z")
    assert_same style(0), style(2)
    assert_equal([true, true, true], [1, 3, 4].map { |x| style(x).prompt? })
    assert_equal [2, true, 1, true], [style(3).fg, style(3).bold?, style(4).fg, style(4).bold?]
    assert_same Obentou::Style::DEFAULT, style(5)
  end

  test "equal prompts share their styles" do
    feed("#{RIGHT}a#{B}x#{RIGHT}b#{B}")
    assert_same style(0), style(2)
  end

  test "a cursor that was saved in a prompt does not bring it back" do
    feed("#{RIGHT}\e[31ma\e7#{B}\e8b")
    assert_equal [true, false], [style(0), style(1)].map(&:prompt?)
    assert_equal 1, style(1).fg
  end

  test "a cursor that was saved before a prompt does not end it" do
    feed("\e[31m\e7#{RIGHT}\e[0m\e8a#{B}b")
    assert_equal [true, false], [style(0), style(1)].map(&:prompt?)
    assert_equal [1, 1], [style(0), style(1)].map(&:fg)
  end

  test "the alternate screen and displayed text have no prompts" do
    feed("\e[?1049h#{RIGHT}a\e[?1049l")
    @terminal.display("#{RIGHT}b")
    feed("c")
    assert_empty marked
  end

  test "text displayed during a prompt is none" do
    feed("#{RIGHT}a")
    @terminal.display("b#{B}\e[1mc")
    feed("d#{B}e")
    assert_equal [0, 3], marked
  end

  test "blank cells are no prompt" do
    feed("abc\r#{RIGHT}\e[K\e[2@\e[44m\e[L\e[X")
    assert_empty marked + marked(1)
  end

  test "programs do not see the mark of a prompt" do
    feed("#{RIGHT}\e[1m\eP$qm\e\\")
    assert_equal "\eP1$r0;1m\e\\", @replies
    feed("x")
    assert_false style(0).decorated?
  end
end
