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

  data("escape sequences" => %W[\e7 \e8], "control sequences" => ["\e[s", "\e[u"],
       "a mode" => ["\e[?1048h", "\e[?1048l"])
  test "the text and the program save the cursor on their own with" do |(save, restore)|
    feed("ab#{save}\r\n\e[32mx")
    @terminal.display("#{save}\e[4;1H\e[31mclock#{restore}")
    feed("#{restore}c")
    assert_equal ["abc", "x", "", "clock"], screen_text(@terminal)
    assert_nil style_at(@terminal, 2, 0).fg
  end

  test "the text does not change the modes that the program has saved" do
    feed("\e[?1h\e[?1s")
    @terminal.display("\e[?1l\e[?1;2004s")
    feed("\e[?1r\e[?2004h\e[?2004r")
    assert_equal([true, true], %i[app_cursor bracketed_paste].map { |name| @terminal.mode?(name) })
    @terminal.display("\ec")
    feed("\e[?1r")
    assert_false @terminal.mode?(:app_cursor)
  end

  test "an image in the text is not a part of the one that the program sends" do
    feed("\e_Ga=T,s=1,v=2,i=7,m=1;AAAA\e\\")
    @terminal.display("\e_Ga=T,s=1,v=1,q=2;AAAAAA==\e\\")
    assert_equal 1, @terminal.screen.placements.size
    feed("\e_Gm=0;AAAAAAA=\e\\")
    assert_equal "\e_Gi=7;OK\e\\", @replies
  end

  # The commands that send an image to iTerm2 in parts.
  def file_in_parts(width)
    data = [Obentou::Graphics::Png.encode(width, 1, "\xFF" * (width * 4))].pack("m0")
    ["MultipartFile=inline=1", "FilePart=#{data[0, 40]}", "FilePart=#{data[40..]}", "FileEnd"]
      .map { |command| "\e]1337;#{command}\a" }
  end

  def shown_widths = @terminal.screen.placements.map { |placement| placement.image.width }

  data("a whole file" => [0..3, [2, 3]], "a file without its end" => [0..2, [3]],
       "parts without a file" => [1..3, [3]])
  test "the file that the program sends in parts is not changed by" do |(range, expected)|
    parts = file_in_parts(3)
    feed(parts.first(2).join)
    @terminal.display(file_in_parts(2)[range].join)
    feed("\r\n#{parts.last(2).join}")
    assert_equal expected, shown_widths
  end

  test "a full reset in the text ends the files of the program and of the text" do
    parts = file_in_parts(3)
    feed(parts.first(3).join)
    @terminal.display("\ec")
    feed(parts.last)
    @terminal.display("#{parts.first(3).join}\ec#{parts.last}")
    assert_empty shown_widths
  end

  test "a full reset of the program ends its file after a text" do
    parts = file_in_parts(3)
    feed(parts.first(3).join)
    @terminal.display("a")
    feed("\ec#{parts.last}")
    assert_empty shown_widths
  end

  test "the program does not finish the images of a text that began with a full reset" do
    parts = file_in_parts(3)
    @terminal.display("\ec#{parts.first(3).join}\e_Ga=T,s=1,v=1,i=7,m=1;AAAA\e\\")
    feed("#{parts.last}\e_Gm=0;AA==\e\\")
    assert_empty shown_widths
  end

  data("ISO 8859-1" => Encoding::ISO_8859_1, "UTF-16" => Encoding::UTF_16LE, "bytes" => Encoding::BINARY)
  test "shows text in the encoding" do |encoding|
    text = encoding == Encoding::BINARY ? "é\e[1mü".b : "é\e[1mü".encode(encoding)
    @terminal.display(text)
    assert_equal "éü", screen_text(@terminal)[0]
  end

  test "shows a mark for characters that have no place in the encoding" do
    @terminal.display("a\x81b".dup.force_encoding(Encoding::Windows_1252))
    assert_equal "a\uFFFDb", screen_text(@terminal)[0]
  end
end
