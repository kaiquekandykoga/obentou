# frozen_string_literal: true

require "timeout"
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

  data("narrow" => ["a", 200], "wide" => ["弁", 100])
  test "a large count does not take long when the character is" do |(char, count)|
    terminal = build_terminal(cols: 200, rows: 60)
    Timeout.timeout(5) { terminal.feed("#{char}\e[65535b" * 3000) }
    assert_equal char * count, screen_text(terminal)[0]
  end

  data("inserts" => ["\e[4h", "xxx0123弁6"], "is cut" => ["\e[?7l\e[8C", "0123弁67xx"])
  test "repeats a character in a row that" do |(mode, expected)|
    feed("0123弁6789\r#{mode}x\e[2b")
    assert_equal expected, screen_text(@terminal)[0]
  end

  # A hundred characters fill two and a half screens.
  data(
    "narrow" => ["x\e[99b", 9], "from the second column" => [" x\e[99b", 1], "wide" => ["弁\e[99b", 9],
    "in an odd width" => ["弁\e[98b", 6, 9], "a huge count" => ["x\e[65532b", 6, 7]
  )
  test "a count that fills the screen ends where the last character does" do |(input, x, cols)|
    terminal = build_terminal(cols: cols || 10)
    terminal.feed(input)
    assert_equal [x, 3], cursor(terminal)
  end

  data(
    "control" => "\b", "null" => "\0", "sequence" => "\eE", "cursor movement" => "\e[H", "style" => "\e[1m",
    "repetition" => "\e[b", "unknown sequence" => "\e[99z", "title" => "\e]2;a\a", "image" => "\ePq\e\\",
    "graphics command" => "\e_Gq=2;\e\\"
  )
  test "a character is not repeated after a" do |between|
    feed("abc#{between}")
    before = [screen_text(@terminal), cursor(@terminal)]
    feed("\e[2b")
    assert_equal before, [screen_text(@terminal), cursor(@terminal)]
  end

  data("NRC set" => "\e(%5", "Hebrew set" => "\e(\"4", "Greek set" => "\e(\"?")
  test "a character set with a longer name replaces the first set" do |designate|
    feed("\e(0q\e)0#{designate}q\x0Eq")
    assert_equal "─q─", screen_text(@terminal)[0]
  end

  data("LS2" => ["\e*0\en", "──"], "LS3" => ["\e+0\eo", "──"], "SS2" => ["\e*0\eN", "─q"], "SS3" => ["\e+0\eO", "─q"],
       "SS2 as a C1 control" => ["\e*0\u008E", "─q"], "SS3 as a C1 control" => ["\e+0\u008F", "─q"],
       "SS2 and a style" => ["\e*0\eN\e[1m", "─q"], "SS2 of the plain set" => ["\e(0\eN", "q─"])
  test "the third and the fourth character set are used after" do |(shift, expected)|
    [["#{shift}qq"], "#{shift}qq".chars].each do |chunks|
      terminal = build_terminal
      chunks.each { |chunk| terminal.feed(chunk) }
      assert_equal expected, screen_text(terminal)[0]
    end
  end

  data("G0" => ["\e(Aa#b", "a£b"], "the plain set again" => ["\e(A#\e(B#", "£#"], "G1" => ["\e)A#\x0E#\x0F#", "#£#"],
       "G2" => ["\e*A#\en#", "#£"], "G3" => ["\e+A#\eo#", "#£"], "a single shift" => ["\e*A\eN##", "£#"],
       "a saved cursor" => ["\e(A\e7\e(B#\e[1;5H\e8#", "£"], "a soft reset" => ["\e(A#\e[!p#", "£#"],
       "a full reset" => ["\e(A#\ec#", "#"], "a repetition" => ["\e(A#\e[2b", "£££"],
       "other characters" => ["\e(Aq_~é$", "q_~é$"], "a set of 96 characters" => ["\e-A\x0E#", "#"],
       "a longer name" => ["\e(%A#", "#"])
  test "shows the pound sign of the British character set with" do |(input, expected)|
    [[input], input.chars].each do |chunks|
      terminal = build_terminal
      chunks.each { |chunk| terminal.feed(chunk) }
      assert_equal expected, screen_text(terminal)[0]
    end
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
    assert_equal "\e[2;3R\e[0n\e[?62;4;21;22;28;52c\e[>1;100;0c", @replies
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

  data("a mark" => ["🇧\u0301", 1], "a joiner" => ["🇧\u200D", 1], "a variation selector" => ["🇧\uFE0F", 1],
       "another letter" => ["🇧🇷", 2], "another letter and a mark" => ["🇧🇷\u0301", 2])
  test "the letter of a flag takes as many cells whole and split with" do |(cluster, width)|
    text = "#{cluster}x"
    [[text], text.chars, text.b.chars].each do |chunks|
      @terminal = build_terminal
      chunks.each { |chunk| feed(chunk) }
      assert_equal [width + 1, 0], cursor(@terminal), chunks.inspect
      assert_equal text, screen_text(@terminal)[0], chunks.inspect
    end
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

  test "switching automatic wrapping off cancels a pending wrap" do
    terminal = build_terminal(cols: 5)
    terminal.feed("abcde\e[?7lX")
    assert_equal ["abcdX", ""], screen_text(terminal).first(2)
  end

  test "a soft reset switches automatic wrapping on for both screens" do
    terminal = build_terminal(cols: 5)
    terminal.feed("\e[?7l\e[?1049h\e[!p\e[?1049l\rabcdefg")
    assert_equal %w[abcde fg], screen_text(terminal).first(2)
  end

  test "the alignment test resets the margins and moves the cursor to the top left" do
    terminal = build_terminal(cols: 5, rows: 3)
    terminal.feed("abcdefg\e[1;2r\e[2;3H\e#8")
    assert_equal ["EEEEE"] * 3, screen_text(terminal)
    assert_equal [0, 0], cursor(terminal)
    assert_equal [0, 2], [terminal.screen.top, terminal.screen.bottom]
    assert_true terminal.screen.lines.none?(&:wrapped)
  end

  test "the alignment test resets the attributes of the style" do
    feed("\e[1;4;31m\e#8x")
    assert_equal Obentou::Style::DEFAULT.with(fg: 1), style_at(@terminal, 0, 0)
    feed("\e[m\e[7m\e#8x")
    assert_same Obentou::Style::DEFAULT, style_at(@terminal, 0, 0)
  end

  test "a reset drops an image that was only transmitted in part" do
    feed("\e_Ga=t,i=1,s=1,v=1,m=1;AAAA\e\\\ec\e_Ga=T,i=2,s=1,v=1;AAAAAA==\e\\")
    assert_equal "\e_Gi=2;OK\e\\", @replies
    assert_equal([2], @terminal.screen.placements.map { |placement| placement.image.id })
  end

  data("line breaks" => "YmVu\ndG8=", "carriage returns" => "YmVu\r\ndG8=\r\n", "no padding" => "YmVudG8")
  test "accepts Base64 for the clipboard with" do |encoded|
    feed("\e]52;c;#{encoded}\a")
    assert_equal [[:clipboard, "bento"]], @events
  end

  data("a request" => "?", "other characters" => "YmV!dG8=", "a cut group" => "YmVud", "inner padding" => "Yg==YmVu")
  test "ignores for the clipboard" do |encoded|
    feed("\e]52;c;#{encoded}\a")
    assert_empty @events
  end

  test "the underscore is a blank in the DEC line drawing set" do
    feed("\e(0_q")
    assert_equal " ─", screen_text(@terminal)[0]
  end

  test "obeys C1 controls" do
    feed("a\u0085b\u009B1mc\u0084d\u008De\r\u0088")
    assert_equal ["a", "bc e", "  d"], screen_text(@terminal).first(3)
    assert_equal([false, true], [0, 1].map { |x| style_at(@terminal, x, 1).bold? })
  end
end
