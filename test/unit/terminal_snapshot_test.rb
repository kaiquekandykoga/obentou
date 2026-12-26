# frozen_string_literal: true

require "test_helper"

# What a terminal shows, as text that can be kept in a file and shown again later.
class TerminalSnapshotTest < Test::Unit::TestCase
  include TerminalHelpers

  MARKS = Obentou::Style::MARKS

  def terminal_with(text, **)
    build_terminal(**).tap { |terminal| terminal.feed(text.b) }
  end

  def reopen(contents, **)
    build_terminal(**).tap { |terminal| terminal.restore(contents.history, contents.screen) }
  end

  def contents(text, limit: 100, prompt: true, **) = terminal_with(text, **).contents(limit:, prompt:)
  def history_text(terminal) = terminal.screen.history.map { |line| line.text.rstrip }

  # The cells of a row up to the last one that shows something.
  def cells(line)
    styles = line.styles.first(line.length).map { |style| style.with(flags: style.flags & ~MARKS) }
    [line.chars.first(line.length), styles, line.wrapped, line.gap?]
  end

  def rows(terminal) = (terminal.screen.history + terminal.screen.lines).map { |line| cells(line) }

  def state(terminal)
    screen = terminal.screen
    [rows(terminal), screen.history.size, screen.position, screen.base, screen.scroll_offset, screen.saved_position,
     terminal.alternate?]
  end

  # The cursor of all these is on the last row, and goes to the next one.
  data(
    "text" => "one\r\ntwo\r\n\r\nfour",
    "indexed colors" => "\e[31ma\e[92;44mb\e[38;5;200mc\e[48;5;16md\e[me",
    "direct colors" => "\e[38;2;1;2;3ma\e[48;2;0;0;0mb\e[mc",
    "attributes" => "\e[1ma\e[2mb\e[3mc\e[5md\e[7me\e[8mf\e[9mg\e[53mh\e[22;27mi",
    "underlines" => "\e[4ma\e[4:3mb\e[58;5;3mc\e[58;2;9;8;7md\e[21me\e[59mf",
    "links" => "\e]8;;http://a.b/?c;d\e\\ab\e[1mc\e]8;id=1;http://e\e\\d\e]8;;\e\\e",
    "a link that ends with its line" => "\e]8;;http://a.b\e\\ab\r\ncd\e]8;;\e\\e",
    "wide characters" => "弁当 a弁\r\n\e[31m弁\e[32m当",
    "clusters" => "👨‍👩‍👧e\u0301x❤\uFE0F🇧🇷👍🏽",
    "marks that join no cluster" => "\u1000\u102C\u0E01\u0E33a",
    "characters that would join" => "🇧\e[m🇷\e[ma\u0600\e[mb",
    "a character that would become wide" => "x❤\e[m\uFE0Fy",
    "wrapped text" => "0123456789abcdefghijk",
    "a full row" => "0123456789\r\nabc",
    "a gap before a wide character" => "012345678弁x",
    "a gap that a program has filled" => "012345678弁x\e[1;10Hy\e[2;4H",
    "a background" => "\e[44mab\e[K\r\n\e[m\e[2;3Hx\e[41m  \e[m",
    "a background that wraps" => "\e[44m0123456789abc\e[m",
    "blanks before text" => "\e[2;5Hx",
    "protected text" => "\e[1\"qa\e[0\"qb"
  )
  test "shows the same again" do |text|
    terminal = terminal_with(text)
    kept = terminal.contents(limit: 100)
    again = reopen(kept, rows: 5)
    assert_equal rows(terminal), rows(again).first(4)
    assert_equal [0, terminal.screen.y + 1], cursor(again)
    assert_equal "", kept.history
  end

  # The rows look the same, but nothing says any more how they came to be.
  data("a gap before a wide character that has gone" => ["012345678弁x\e[2;1Hab\e[2;4H", %w[012345678 abx]],
       "a full row before an empty one" => ["0123456789a\r\e[K\r\nb", ["0123456789", "", "b"]],
       "wrapped rows that are empty" => ["#{" " * 25}\e[1;1Ha\e[4;1Hb", ["a", "", "", "b"]])
  test "keeps text in its rows" do |(text, expected)|
    assert_equal expected, screen_text(reopen(contents(text), rows: 6)).first(expected.size)
  end

  test "shows the same history again" do
    lines = (1..12).map { |index| "\e[3#{index % 8}mline #{index}\e[m#{" and much more" if (index % 3).zero?}" }
    terminal = terminal_with(lines.join("\r\n"), rows: 5)
    again = reopen(terminal.contents(limit: 100), rows: 6)
    assert_equal rows(terminal), rows(again).first(rows(terminal).size)
    assert_equal history_text(terminal), history_text(again)
    assert_equal [0, 5], cursor(again)
  end

  test "keeps text, colors and links, and nothing else" do
    kept = contents("\e[2J\e[Ha\tb \r\n\e[31mc\e[1md\r\n\e]8;;x:y\ae\e]8;;\af\e]0;title\a")
    assert_equal "", kept.history
    assert_equal "a       b\r\n\e[0;31mc\e[0;1;31md\e[0m\r\n\e[0;1;31m\e]8;;x:y\e\\e\e]8;;\e\\f\e[0m", kept.screen
    assert_equal [Encoding::UTF_8] * 2, [kept.history.encoding, kept.screen.encoding]
  end

  test "does not repeat a style for marks that do not show" do
    assert_equal "\e[0;31mabc\e[0m", contents("\e[31ma\e[1\"qb\e]133;A;k=s\ac").screen
  end

  test "drops a link with control characters" do
    assert_equal "ab", contents("\e]8;;x:\ny\aa\e]8;;x:\u0085y\ab").screen
  end

  test "joins wrapped rows, so that they fit another width" do
    kept = contents("0123456789abcdefgh弁xy\r\nend", rows: 6)
    assert_equal "0123456789abcdefgh弁xy\r\nend", kept.screen
    assert_equal ["0123456789abcdefgh弁", "xy", "end", ""], screen_text(reopen(kept, cols: 20))
    assert_equal ["0123456", "789abcd", "efgh弁x", "y", "end", ""], screen_text(reopen(kept, cols: 7, rows: 6))
  end

  test "drops the gap before a wide character that did not fit" do
    assert_equal "012345678弁", contents("012345678弁").screen
  end

  data("at the end of a row" => "0123456789abcdefghijklm",
       "at a gap" => "012345678弁bcdefghijklm",
       "with a color" => "\e[1;42m0123456789abcdefghijklm\e[m")
  test "does not break a line that wraps from the history into the grid" do |text|
    terminal = terminal_with("first\r\n#{text}\r\nx", rows: 3)
    assert_equal 2, terminal.screen.history.size
    kept = terminal.contents(limit: 100)
    assert_false kept.history.end_with?("\r\n")
    again = reopen(kept, rows: 5)
    assert_equal rows(terminal), rows(again).first(5)
    assert_equal 2, again.screen.history.size
    wide = reopen(kept, cols: 40, rows: 5)
    assert_equal ["first"], history_text(wide)
    assert_equal text.gsub(/\e\[[\d;]*m/, ""), screen_text(wide)[0]
  end

  test "keeps a grid that was cleared" do
    terminal = terminal_with("1\r\n2\r\n3\r\n4\r\n5\r\n6\e[H\e[2J", rows: 4)
    kept = terminal.contents(limit: 100)
    assert_equal ["1\r\n2\r\n", ""], kept.to_h.values
    again = reopen(kept, rows: 4)
    assert_equal [%w[1 2], [""] * 4, [0, 0]], [history_text(again), screen_text(again), cursor(again)]
  end

  test "leaves no blank rows in the history" do
    again = reopen(Obentou::Terminal::Snapshot::Contents.new(history: "1\r\n\r\n3\r\n", screen: "a"), rows: 10)
    assert_equal [["1", "", "3"], "a", [0, 1]], [history_text(again), screen_text(again)[0], cursor(again)]
  end

  test "ends a history that nothing continues" do
    again = reopen(Obentou::Terminal::Snapshot::Contents.new(history: "1\r\n2", screen: ""))
    assert_equal [%w[1 2], [""] * 4, [0, 0]], [history_text(again), screen_text(again), cursor(again)]
  end

  test "scrolls when the grid is full" do
    again = reopen(contents("1\r\n2\r\n3\r\n4"))
    assert_equal [["1"], ["2", "3", "4", ""], [0, 3]], [history_text(again), screen_text(again), cursor(again)]
  end

  test "drops empty rows at the end, also that of the cursor" do
    assert_equal "a\r\n\r\nb", contents("a\r\n\r\nb").screen
    assert_equal "a", contents("a\r\n\r\n").screen
    assert_equal "a\r\n\r\nb", contents("a\r\n\r\nb\e[H").screen
  end

  test "opening again and again adds no rows" do
    terminal = terminal_with("1\r\n2\r\n3\r\n4\r\n5\r\n")
    first = terminal.contents(limit: 100)
    3.times { terminal = reopen(terminal.contents(limit: 100)) }
    assert_equal %w[1 2 3 4 5], (history_text(terminal) + screen_text(terminal)).first(5)
    assert_equal first.to_h.values.join, terminal.contents(limit: 100).to_h.values.join
  end

  test "keeps the newest rows of the history" do
    text = (1..9).to_a.join("\r\n")
    assert_equal ["4\r\n5\r\n", ""], [contents(text, limit: 2).history, contents(text, limit: 0).history]
    assert_equal "6\r\n7\r\n8\r\n9", contents(text, limit: 0).screen
  end

  test "works without a history" do
    terminal = terminal_with("1\r\n2\r\n3\r\n4\r\n5", history_limit: 0)
    assert_equal ["", "2\r\n3\r\n4\r\n5"], terminal.contents(limit: 100).to_h.values
    again = build_terminal(history_limit: 0)
    again.restore("a\r\nb\r\nc\r\nd\r\ne\r\nf\r\n", "g")
    assert_equal [[], ["g", "", "", ""], [0, 1]], [history_text(again), screen_text(again), cursor(again)]
  end

  # -- Prompts -----------------------------------------------------------

  data(
    "a prompt" => ["out\r\n$ ls", "out"],
    "one that wraps" => ["out\r\n$ 0123456789abc", "out"],
    "a cursor inside of it" => ["out\r\n$ 0123456789abc\e[2;3H", "out"],
    "text below the cursor" => ["out\r\n$ l\r\nlist\e[2;3H", "out"],
    "an empty row above" => ["out\r\n\r\n$ ", "out\r\n"],
    "one with two lines" => ["out\r\n~/dir\r\n$ ls", "out\r\n~/dir"],
    "nothing else" => ["$ ", ""],
    "a mark" => ["out\r\n\e]133;A\a~/dir\r\n$ \e]133;B\als", "out"],
    "a mark, and an input with two lines" => ["out\r\n\e]133;A\a$ \e]133;B\aa\r\n> b", "out"],
    "a mark that was used" => ["\e]133;A\a$ \e]133;B\als\r\n\e]133;C\aout\r\nsh$ ", "$ ls\r\nout"],
    "a command that has finished" => ["\e]133;A\a$ \e]133;B\a\r\n\e]133;D\a% ", "$"]
  )
  test "leaves out the prompt of a shell that waits" do |(text, expected)|
    terminal = terminal_with(text)
    assert_equal expected, terminal.contents(limit: 100, prompt: false).screen
    again = reopen(terminal.contents(limit: 100, prompt: false))
    assert_equal [0, expected.empty? ? 0 : expected.count("\n") + 1], cursor(again)
  end

  data("with a mark" => "\e]133;A\a", "without one" => "")
  test "leaves out a prompt that began in the history" do |mark|
    kept = contents("1\r\n2\r\n#{mark}$ #{"0123456789" * 5}", prompt: false)
    assert_equal ["1\r\n2\r\n", ""], kept.to_h.values
    assert_equal "2\r\n", contents("1\r\n2\r\n#{mark}$ #{"0123456789" * 5}", limit: 1, prompt: false).history
  end

  # -- Alternate screen --------------------------------------------------

  test "shows the alternate screen after the primary one" do
    terminal = terminal_with("1\r\n2\r\n3\r\n4\r\n$ vi\e[?1049h\e[Hfile\e[3;1H\e[7m-- 1 --\e[m\e[H")
    [true, false].each do |prompt|
      kept = terminal.contents(limit: 100, prompt:)
      assert_equal ["1\r\n", "2\r\n3\r\n4\r\n$ vi\r\nfile\r\n\r\n\e[0;7m-- 1 --\e[0m"], kept.to_h.values
    end
    again = reopen(terminal.contents(limit: 100), rows: 9)
    assert_false again.alternate?
    assert_equal ["2", "3", "4", "$ vi", "file", "", "-- 1 --", "", ""], screen_text(again)
  end

  test "shows an alternate screen alone when there is nothing else" do
    assert_equal "file", contents("\e[?1049h\e[Hfile").screen
    assert_equal "a", contents("a\e[?1049h").screen
  end

  # -- Limits of both ----------------------------------------------------

  test "reading changes nothing" do
    ["#{"\e[31m0123456789弁" * 9}\e]133;A\a$ ", "a\e[?1049hb"].each do |text|
      terminal = terminal_with(text)
      before = state(terminal)
      [true, false].each { |prompt| terminal.contents(limit: 5, prompt:) }
      assert_equal before, state(terminal)
    end
  end

  test "leaves the terminal like a new one" do
    terminal = build_terminal(cols: 20)
    terminal.restore("\e[31mred", "\e[1m\e]8;;x:y\e\\bold")
    terminal.feed("\ta")
    assert_equal Obentou::Style::DEFAULT, style_at(terminal, 8, 1)
    assert_equal "        a", screen_text(terminal)[1]
  end

  test "shows only text, colors and links" do
    terminal = build_terminal(cols: 40)
    terminal.restore("\e]0;title\a\a\e[?1049h\e[4h\e(0\e[2;3r",
                     "a\e]52;c;YQ==\e\\\e[c\u009B5n\e]7;file:///x\a\ec\e[3g\eHq\t")
    assert_equal ["", []], [@replies, @events]
    assert_equal ["", nil, false, false], [terminal.title, terminal.cwd, terminal.alternate?, terminal.mode?(:insert)]
    assert_equal [0, 3], [terminal.screen.top, terminal.screen.bottom]
    terminal.feed("q\tb")
    assert_equal "q       b", screen_text(terminal)[terminal.screen.y]
  end

  data("invalid bytes" => "\xFF\xE5a", "binary" => "\xE5\xBC\x81\xFF".b, "UTF-16" => "a弁".encode("UTF-16LE"),
       "an open sequence" => "a\e[3", "an open link" => "a\e]8;;x", "an escape" => "a\e", "a null" => "a\0b\x7F",
       "a long sequence" => "a\e[#{"1;" * 9000}mb", "marks" => "\u0301\u200D", "breaks" => "\n\r\r\n\n")
  test "shows garbage without raising" do |text|
    [[text, text], [text, ""], ["", text]].each do |history, screen|
      terminal = build_terminal
      assert_nothing_raised { terminal.restore(history.dup.freeze, screen.dup.freeze) }
      terminal.feed("z")
      assert_equal "z", screen_text(terminal)[terminal.screen.y]
    end
  end
end
