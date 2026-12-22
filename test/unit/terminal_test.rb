# frozen_string_literal: true

require "test_helper"

class TerminalTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)

  test "prints text and moves the cursor" do
    feed("hi\r\nyou")
    assert_equal ["hi", "you", "", ""], screen_text(@terminal)
    assert_equal [3, 1], cursor(@terminal)
  end

  test "prints wide characters and combining marks" do
    feed("弁当e\u0301x")
    assert_equal "弁当e\u0301x", screen_text(@terminal)[0]
    assert_equal [6, 0], cursor(@terminal)
  end

  test "joins a combining mark that arrives in a later chunk" do
    feed("e")
    feed("\u0301")
    assert_equal "e\u0301", screen_text(@terminal)[0]
  end

  test "wraps a wide character that does not fit" do
    feed("123456789弁")
    assert_equal %w[123456789 弁], screen_text(@terminal).first(2)
  end

  test "moves the cursor within bounds" do
    feed("\e[3;5H")
    assert_equal [4, 2], cursor(@terminal)
    feed("\e[99A\e[99C")
    assert_equal [9, 0], cursor(@terminal)
    feed("\e[2B\e[3D")
    assert_equal [6, 2], cursor(@terminal)
    feed("\e[2G\e[4d")
    assert_equal [1, 3], cursor(@terminal)
  end

  test "erases parts of the display" do
    feed("aaaa\r\nbbbb\r\ncccc\e[2;3H\e[K")
    assert_equal %w[aaaa bb cccc], screen_text(@terminal).first(3)
    feed("\e[1J")
    assert_equal ["", "", "cccc"], screen_text(@terminal).first(3)
    feed("\e[2J")
    assert_equal ["", "", "", ""], screen_text(@terminal)
  end

  test "erased cells keep the current background" do
    feed("\e[41m\e[K")
    assert_equal 1, style_at(@terminal, 5, 0).bg
  end

  test "edits characters and lines" do
    feed("abcdef\e[1;2H\e[2P")
    assert_equal "adef", screen_text(@terminal)[0]
    feed("\e[2@")
    assert_equal "a  def", screen_text(@terminal)[0]
    feed("\e[L")
    assert_equal ["", "a  def"], screen_text(@terminal).first(2)
    feed("\e[M")
    assert_equal "a  def", screen_text(@terminal)[0]
    feed("\e[1;1H\e[3X")
    assert_equal "   def", screen_text(@terminal)[0]
  end

  test "repeats the last character" do
    feed("x\e[3b")
    assert_equal "xxxx", screen_text(@terminal)[0]
  end

  test "honours the scroll region and origin mode" do
    feed("1\r\n2\r\n3\r\n4\e[2;3r\e[3;1H\n")
    assert_equal ["1", "3", "", "4"], screen_text(@terminal)
    feed("\e[?6h\e[1;1Hx")
    assert_equal "x", screen_text(@terminal)[1]
  end

  test "switches to the alternate screen and back" do
    feed("main\e[?1049halt")
    assert_true @terminal.alternate?
    assert_equal "    alt", screen_text(@terminal)[0]
    feed("\e[?1049l")
    assert_equal "main", screen_text(@terminal)[0]
    assert_equal [4, 0], cursor(@terminal)
  end

  test "saves and restores the cursor with its style" do
    feed("\e[31m\e[2;2H\e7\e[0m\e[H\e8x")
    assert_equal 1, style_at(@terminal, 1, 1).fg
  end

  test "stops at tabs" do
    terminal = build_terminal(cols: 20)
    terminal.feed("\tx\e[1;4H\eH\e[1;1H\ty")
    assert_equal "   y    x", screen_text(terminal)[0]
    terminal.feed("\e[3g\r\tz")
    assert_equal 19, cursor(terminal)[0]
  end

  test "translates the DEC line drawing set" do
    feed("\e(0lqk\e(Bq")
    assert_equal "┌─┐q", screen_text(@terminal)[0]
    feed("\r\n\e)0\x0Ex\x0Fx")
    assert_equal "│x", screen_text(@terminal)[1]
  end

  test "answers status and attribute requests" do
    feed("\e[2;3H\e[6n\e[5n\e[c\e[>c")
    assert_equal "\e[2;3R\e[0n\e[?62;4;22c\e[>1;100;0c", @replies
  end

  test "reports modes" do
    feed("\e[?2004h\e[?2004$p\e[?2026$p\e[?9999$p")
    assert_equal "\e[?2004;1$y\e[?2026;2$y\e[?9999;0$y", @replies
  end

  test "reports sizes in pixels and cells" do
    @terminal.set_cell_size(9, 18)
    feed("\e[14t\e[16t\e[18t")
    assert_equal "\e[4;72;90t\e[6;18;9t\e[8;4;10t", @replies
  end

  test "sets the title" do
    feed("\e]2;lunch\a")
    assert_equal "lunch", @terminal.title
    assert_include @events, [:title, "lunch"]
  end

  test "reports and changes colors" do
    feed("\e]11;#102030\a\e]11;?\a\e]4;1;?\a")
    assert_equal 0x102030, @terminal.palette.background
    assert_match(%r{\A\e\]11;rgb:1010/2020/3030\a\e\]4;1;rgb:}, @replies)
    feed("\e]111\a")
    assert_not_equal 0x102030, @terminal.palette.background
  end

  test "attaches hyperlinks to cells" do
    feed("\e]8;id=1;https://example.com/a;b\e\\link\e]8;;\e\\x")
    assert_equal "https://example.com/a;b", style_at(@terminal, 0, 0).link
    assert_nil style_at(@terminal, 4, 0).link
  end

  test "a style reset keeps the open hyperlink" do
    feed("\e]8;;http://a.b\a\e[1mx\e[0my\e]8;;\a")
    assert_equal "http://a.b", style_at(@terminal, 1, 0).link
  end

  test "writes the clipboard but never reveals it" do
    feed("\e]52;c;#{["bento"].pack("m0")}\a\e]52;c;?\a")
    assert_equal [[:clipboard, "bento"]], @events
    assert_empty @replies
  end

  test "reports the working directory" do
    feed("\e]7;file://host/tmp/a%20b\a")
    assert_equal "/tmp/a b", @terminal.cwd
  end

  test "rings the bell" do
    feed("\a")
    assert_equal [[:bell]], @events
  end

  test "changes the cursor shape" do
    feed("\e[5 q")
    assert_equal :bar, @terminal.cursor_shape
    assert_true @terminal.cursor_blink?
    feed("\e[2 q\e[?25l")
    assert_equal :block, @terminal.cursor_shape
    assert_false @terminal.cursor_visible?
  end

  test "holds rendering during a synchronized update" do
    feed("\e[?2026h")
    assert_true @terminal.synchronized?
    feed("\e[?2026l")
    assert_false @terminal.synchronized?
  end

  test "resets everything" do
    feed("\e[31mabc\e[?25l\e[?1h\ecx")
    assert_equal "x", screen_text(@terminal)[0]
    assert_nil style_at(@terminal, 0, 0).fg
    assert_true @terminal.cursor_visible?
    assert_false @terminal.mode?(:app_cursor)
  end

  test "survives huge parameters and random input" do
    feed("x\e[99999999999b\e[99999999999L\e[99999999999@\e[99999999999S\e[0;0r")
    random = Random.new(42)
    200.times { feed(random.bytes(64)) }
    alphabet = ["\e", "[", "]", "?", ";", "1", "9", "h", "l", "m", "H", "J", "K", "r", "S", "弁", "\u0301", "\n"]
    5000.times { feed(alphabet.sample(random:)) }
    @terminal.resize(7, 3)
    assert_true(@terminal.screen.lines.all? { |line| line.chars.size == 7 && line.styles.size == 7 })
  end

  test "rewrapping keeps a space at the end of a row" do
    terminal = build_terminal(cols: 6)
    terminal.feed("hello world")
    terminal.resize(20, 4)
    assert_equal "hello world", screen_text(terminal)[0]
  end

  test "rewrapping keeps a space before a wide character that starts the next row" do
    terminal = build_terminal(cols: 6)
    terminal.feed("abcde 弁")
    terminal.resize(20, 4)
    assert_equal "abcde 弁", screen_text(terminal)[0]
    assert_equal [8, 0], cursor(terminal)
  end

  test "rewrapping removes the gap before a wide character that did not fit" do
    terminal = build_terminal(cols: 5)
    terminal.feed("弁弁弁")
    [6, 3, 5, 20].each { |cols| terminal.resize(cols, 4) }
    assert_equal "弁弁弁", screen_text(terminal)[0]
    assert_equal [6, 0], cursor(terminal)
  end

  test "rewrapping keeps text written into the gap" do
    terminal = build_terminal(cols: 5)
    terminal.feed("弁弁弁\e[1;5Hx")
    terminal.resize(20, 4)
    assert_equal "弁弁x弁", screen_text(terminal)[0]
  end

  data("wider" => [10, 4, %w[abcdef]],
       "only higher" => [5, 6, %w[abcde f]],
       "narrower" => [3, 4, %w[abc def]])
  test "a resize keeps the pending wrap" do |(cols, rows, expected)|
    terminal = build_terminal(cols: 5)
    terminal.feed("abcde")
    terminal.resize(cols, rows)
    terminal.feed("f")
    assert_equal expected, screen_text(terminal).reject(&:empty?)
  end

  test "a resize to the end of the text leaves a wrap pending" do
    terminal = build_terminal(cols: 6)
    terminal.feed("abcdef")
    terminal.resize(3, 4)
    terminal.feed("g")
    assert_equal ["abc", "def", "g", ""], screen_text(terminal)
  end

  test "a resize without automatic wrapping leaves no wrap pending" do
    terminal = build_terminal(cols: 10)
    terminal.feed("\e[?7labcde")
    terminal.resize(5, 4)
    terminal.feed("f")
    assert_equal "abcdf", screen_text(terminal)[0]
  end

  data("wider" => [10, 4, ["abcdef", ""]],
       "only higher" => [5, 6, %w[abcde f]],
       "narrower" => [3, 4, ["abf", ""]])
  test "a resize of the alternate screen keeps the pending wrap" do |(cols, rows, expected)|
    terminal = build_terminal(cols: 5)
    terminal.feed("\e[?1049habcde")
    terminal.resize(cols, rows)
    terminal.feed("f")
    assert_equal expected, screen_text(terminal).first(2)
  end

  test "the saved cursor follows its text when the height changes" do
    feed("#{(1..10).to_a.join("\r\n")}\e[?1049h")
    @terminal.resize(10, 8)
    feed("\e[?1049l>")
    assert_equal %w[3 4 5 6 7 8 9 10>], screen_text(@terminal)
  end

  data("ESC 7" => ["\e7", "\e8"], "CSI s" => ["\e[s", "\e[u"], "mode 1049" => ["\e[?1049h", "\e[?1049l"])
  test "the saved cursor follows its text when the width changes" do |(save, restore)|
    feed("abcdefgh\r\nxy#{save}")
    @terminal.resize(3, 4)
    feed("#{restore}>")
    assert_equal ["abc", "def", "gh", "xy>"], screen_text(@terminal)
  end

  test "the saved cursor keeps its pending wrap" do
    terminal = build_terminal(cols: 5)
    terminal.feed("abcde\e[?1049h\e[?1049lf")
    assert_equal %w[abcde f], screen_text(terminal).first(2)
    terminal.feed("\e[3;1Habcde\e[?1049h")
    terminal.resize(10, 4)
    terminal.feed("\e[?1049lf")
    assert_equal "abcdef", screen_text(terminal)[1] # The first two rows are one line now.
  end

  test "a saved cursor below the text keeps its row" do
    feed("a\e[4;3H\e7\e[1;1H")
    @terminal.resize(5, 6)
    feed("\e8x")
    assert_equal ["a", "", "", "  x", "", ""], screen_text(@terminal)
  end

  test "a saved cursor that scrolled off stays on the screen" do
    feed("1\e7\r\n2\r\n3\r\n4")
    @terminal.resize(10, 2)
    feed("\e8x")
    assert_equal %w[3x 4], screen_text(@terminal)
  end

  test "the saved cursor of the alternate screen follows its row" do
    feed("\e[?1049h1\r\n2\r\n3\r\n4\e7")
    @terminal.resize(10, 2)
    feed("\e8x")
    assert_equal %w[3 4x], screen_text(@terminal)
  end

  test "limits the codepoints of a cell" do
    limit = Obentou::Line::CODEPOINT_LIMIT
    feed("e#{"\u0301" * 1000}\e[2b")
    feed("\r\nf")
    100.times { feed("\u0301") }
    feed("\r\ng")
    feed("\u0301" * 1000)
    assert_equal([limit] * 3, @terminal.screen.lines[0].chars.first(3).map(&:length))
    assert_equal([limit] * 2, @terminal.screen.lines[1..2].map { |line| line.chars[0].length })
    assert_equal [1, 2], cursor(@terminal)
  end

  test "a lower history limit applies to lines that are already there" do
    terminal = build_terminal(cols: 5, rows: 2, history_limit: 100)
    terminal.feed("a\r\n" * 50)
    terminal.history_limit = 5
    assert_equal 5, terminal.screen.history.size
    terminal.feed("b\r\n" * 20)
    assert_equal 5, terminal.screen.history.size
  end
end
