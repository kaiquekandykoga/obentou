# frozen_string_literal: true

require "test_helper"

# Text that a program protects (DECSCA) stays when it erases selectively (DECSED
# and DECSEL), and only then.
class TerminalProtectionTest < Test::Unit::TestCase
  include TerminalHelpers

  ON = "\e[1\"q"
  OFF = "\e[0\"q"
  PIXELS = "\e_Ga=T,q=2,C=1,s=1,v=1,c=5,r=1;AAAAAA==\e\\"

  setup { @terminal = build_terminal(cols: 10, rows: 4) }

  def feed(text) = @terminal.feed(text)
  def screen = @terminal.screen
  def guarded(text) = "#{ON}#{text}#{OFF}"
  def protected_cells(row = 0) = (0...screen.cols).select { |x| style_at(@terminal, x, row).protected? }

  # Whether the next character is protected.
  def protecting?
    feed("\e[4;1Hx")
    style_at(@terminal, 0, 3).protected?
  end

  data("the whole line" => ["\e[?2K", "  CD"], "the line after the cursor" => ["\e[2G\e[?K", "a CD"],
       "the line before the cursor" => ["\e[5G\e[?1K", "  CD f"],
       "the line after a cursor in it" => ["\e[4G\e[?0K", "abCD"],
       "the line before a cursor in it" => ["\e[3G\e[?1K", "  CDef"])
  test "protected text stays when a program erases" do |(erase, expected)|
    input = "ab#{guarded("CD")}ef#{erase}"
    [[input], input.chars].each do |chunks|
      @terminal = build_terminal
      chunks.each { |chunk| feed(chunk) }
      assert_equal [expected, "", "", ""], screen_text(@terminal)
    end
  end

  data("everything" => ["\e[?2J", ["  CD", "", "  CD", ""]],
       "below the cursor" => ["\e[1;2H\e[?J", ["a CD", "", "  CD", ""]],
       "below a cursor in the first column" => ["\e[H\e[?0J", ["  CD", "", "  CD", ""]],
       "above the cursor" => ["\e[3;5H\e[?1J", ["  CD", "", "  CD f", "yz"]],
       "above a cursor in the last column" => ["\e[3;10H\e[?1J", ["  CD", "", "  CD", "yz"]])
  test "protected text stays when a program erases the display, or what is" do |(erase, expected)|
    row = "ab#{guarded("CD")}ef\r\n"
    feed("#{row}wx\r\n#{row}yz#{erase}")
    assert_equal expected, screen_text(@terminal)
  end

  data("protected" => ["a#{ON}弁#{OFF}b\e[3G\e[?K", " 弁", "\e[1G\e[?1K"],
       "beside a protected one" => ["#{ON}弁#{OFF}弁c\e[4G\e[?K", "弁", ""],
       "up to its first half" => ["弁#{ON}c#{OFF}\e[1G\e[?1K", "  c", ""],
       "between protected ones" => ["#{ON}弁#{OFF}弁#{ON}弁\e[?2K", "弁  弁", ""])
  test "a wide character stays whole or goes when it is" do |(input, expected, more)|
    feed(input + more)
    assert_equal expected, screen_text(@terminal)[0]
  end

  data("CSI J" => "\e[H\e[J", "CSI 2 J" => "\e[2J", "CSI K" => "\r\e[K", "CSI 2 K" => "\e[2K",
       "CSI X" => "\r\e[9X", "CSI P" => "\r\e[9P", "text" => "\r  ")
  test "protected text goes with" do |erase|
    feed("#{guarded("AB")}#{erase}")
    assert_equal "", screen_text(@terminal)[0]
    assert_empty protected_cells
  end

  data("0" => "\e[0\"q", "2" => "\e[2\"q", "no parameter" => "\e[\"q", "a soft reset" => "\e[!p",
       "a full reset" => "\ec", "a cursor saved without it" => "#{OFF}\e7#{ON}\e8")
  test "protection ends with" do |input|
    feed("#{ON}a#{input}")
    assert_false protecting?
  end

  data("no attributes" => "\e[m", "an attribute" => "\e[1m", "the end of a link" => "\e]8;;http://a.b\a\e]8;;\a",
       "an unknown value" => "\e[3\"q", "a cursor saved with it" => "\e7#{OFF}\e8",
       "a secondary prompt" => "\e]133;A;k=s\a>\e]133;B\a")
  test "protection goes on after" do |input|
    feed("#{ON}a#{input}")
    assert_true protecting?
  end

  test "a style without protection comes back as the same object" do
    feed("a#{guarded("b")}c\e[1md#{guarded("e")}f#{ON}\e[m#{OFF}g")
    styles = Array.new(7) { |x| style_at(@terminal, x, 0) }
    assert_equal [1, 4], protected_cells
    assert_same Obentou::Style::DEFAULT, styles[2]
    assert_same styles[3], styles[5]
    assert_same Obentou::Style::DEFAULT, styles[6]
  end

  test "repeated characters are protected, but no blank cells and no displayed text" do
    feed("#{ON}a\e[2b\e[44m\e[K\e[2@\e[L\e[X")
    assert_equal [[], [0, 1, 2]], [protected_cells, protected_cells(1)]
    @terminal.display("\e[4;1Hx")
    assert_empty protected_cells(3)
  end

  test "protection does not show" do
    feed("#{ON}a")
    style = style_at(@terminal, 0, 0)
    assert_false style.decorated? || style.hidden?
    assert_same Obentou::Style::DEFAULT, style.erased
  end

  test "protected blanks at the end of a line are no text" do
    feed("ab#{guarded("    ")}\r\nc")
    assert_equal 2, screen.lines[0].length
    @terminal.resize(4, 4)
    assert_equal ["ab", "c", "", ""], screen_text(@terminal)
  end

  test "programs can ask for the protection" do
    feed("\eP$q\"q\e\\#{ON}\eP$q\"q\e\\\eP$qm\e\\#{OFF}\eP$q\"q\e\\")
    assert_equal "\eP1$r0\"q\e\\\eP1$r1\"q\e\\\eP1$r0m\e\\\eP1$r0\"q\e\\", @replies
  end

  # -- What belongs to the rows ----------------------------------------------

  data("its end" => ["01234567#{ON}89ab\e[H\e[?2J", [true, false]],
       "only its start" => ["#{ON}01#{OFF}23456789#{ON}ab\e[H\e[?2J", [false, false]],
       "nothing of the next row" => ["#{ON}0123456789#{OFF}ab\e[H\e[?2J", [false, false]],
       "everything but the gap before a wide character" => ["#{ON}012345678弁\e[H\e[?2J", [true, false]],
       "its end, and the next row is erased alone" => ["#{ON}0123456789#{OFF}ab#{ON}c#{OFF}\e[?2K", [false, false]],
       "its end, and the next row is erased after the cursor" =>
         ["#{ON}0123456789#{OFF}a#{ON}b#{OFF}\r\e[?K", [true, false]],
       "its end, and the next row is erased before the cursor" =>
         ["#{ON}0123456789#{OFF}a#{ON}b#{OFF}c\e[?1K", [true, false]],
       "its end, and the start of the next row" => ["#{ON}0123456789a#{OFF}b\e[?2K", [true, false]])
  test "a row continues in the next one when a program protects" do |(input, expected)|
    feed(input)
    assert_equal expected, screen.lines.first(2).map(&:wrapped)
  end

  test "erasing around protected text uses the background and drops the cached geometry" do
    feed("ab#{guarded("CD")}\r\n#{guarded("0123456789")}")
    screen.lines.each { |line| line.cache = :geometry }
    feed("\e[44m\e[?2J")
    assert_equal [4, 4, nil, nil, 4], Array.new(5) { |x| style_at(@terminal, x, 0).bg }
    assert_equal [2, 3], protected_cells
    assert_nil screen.lines[0].cache
  end

  test "erasing around protected text cancels a pending wrap" do
    ["\e[?K", "\e[?2K", "\e[?J", "\e[?1J", "\e[?2J"].each do |erase|
      @terminal = build_terminal
      feed("#{guarded("0123456789")}#{erase}x")
      assert_equal ["012345678x", ""], screen_text(@terminal).first(2)
    end
  end

  test "erasing around protected text cuts the images there" do
    feed("\e[H\ePq\"1;1;80;16#1~\e\\\e[1;3H#{guarded("CD")}\e[H\e[?2K")
    assert_empty screen.placements
    feed("\e[2;3H#{guarded("CD")}\e[4;1H#{PIXELS}\e[?2J")
    assert_empty screen.placements
    feed("\e[2;1H#{PIXELS}\e[?2J")
    assert_equal 1, screen.placements.size
  end

  test "a command goes when its rows are erased, and stays with a protected prompt" do
    command = "\e]133;A\a$ \e]133;B\als\r\n\e]133;C\aout\r\n\e]133;D\a"
    feed("#{command}\e[?2J")
    assert_empty screen.commands
    feed("\e[H#{ON}#{command}#{OFF}\e[?2J")
    assert_equal(["ls"], screen.commands.map { |known| @terminal.text_of(known) })
  end

  # -- Again and again --------------------------------------------------------

  # A row remembers what is protected on it, until something changes there.
  data("text" => "\e[1;2Hxyz弁", "protected text" => "\e[1;7H#{ON}xy#{OFF}", "text over protected text" => "\e[1;4Hx",
       "a mark" => "\e[1;2H\u0301", "a mark on protected text" => "\e[1;5H\u0301",
       "a character that becomes wide" => "\e[1;1H❤\uFE0F", "one at the end" => "\e[1;10H❤\uFE0Fx",
       "repeated text" => "\e[Hx\e[2b", "inserted cells" => "\e[1;2H\e[2@", "deleted cells" => "\e[1;2H\e[2P",
       "erased cells" => "\e[1;4H\e[2X", "an erased start" => "\e[1;4H\e[1K", "an erased end" => "\e[1;4H\e[K",
       "an erased row" => "\e[1;4H\e[2K", "an erased color" => "\e[1;8H\e[44m\e[2X\e[m",
       "a start erased selectively" => "\e[1;7H\e[45m\e[?1K\e[m",
       "an end erased selectively" => "\e[1;2H\e[45m\e[?K\e[m",
       "another color" => "\e[45m\e[?2J\e[m", "a deleted row" => "\e[H\e[M", "an inserted row" => "\e[H\e[L",
       "the alignment test" => "\e#8", "a scrolled screen" => "\e[4;1H\n")
  test "erasing again finds what is protected after" do |change|
    text = "ab#{guarded("CD")}ef\r\n#{guarded("弁")}x#{guarded("弁")}"
    ["\e[?2J", "\e[?2K", "\e[1;4H\e[?K", "\e[1;4H\e[?1K", "\e[44m\e[?2J\e[m"].each do |erase|
      known, fresh = [erase, ""].map do |before|
        build_terminal.tap { |terminal| terminal.feed("#{text}#{"\e[H#{before}" * 2}#{erase}#{change}") }
      end
      fresh.screen.lines.each { |line| line.replace(line.chars, line.styles) }
      known.screen.lines.each(&:unwrap)
      [known, fresh].each { |terminal| terminal.feed("\e[H\e[?2J") }
      assert_equal state(fresh), state(known), erase.inspect
    end
  end

  test "erasing again finds what is protected after another size" do
    [6, 3, 14].each do |cols|
      feed("\e[H\e[2Jab#{guarded("CD")}ef\e[?2J")
      @terminal.resize(cols, 4)
      feed("\e[Hxy\e[?2J")
      assert_equal cols == 3 ? ["  C", "D", "", ""] : ["  CD", "", "", ""], screen_text(@terminal)
    end
  end

  data("nothing" => "", "a cell in every row" => (1..60).map { |row| "\e[#{row};5H#{ON}X#{OFF}" }.join,
       "every other cell" => (1..60).map { |row| "\e[#{row}H#{"#{ON}X#{OFF} " * 100}" }.join)
  test "a program can erase selectively again and again when it protects" do |text|
    ["\e[?2J", "\e[?J", "\e[?1J", "\e[?K"].each do |erase|
      @terminal = build_terminal(cols: 200, rows: 60)
      feed("#{text}\e[30;100H")
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      feed(erase * (16_384 / erase.bytesize))
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1, erase.inspect
    end
  end

  test "images over protected cells do not make that slow" do
    @terminal = build_terminal(cols: 100, rows: 60)
    @terminal.set_cell_size(4, 6)
    feed("#{(1..60).map { |row| "\e[#{row}H#{"#{ON}X#{OFF} " * 50}" }.join}\e[H\ePq\"1;1;400;360#1~\e\\\e[?2J")
    assert_equal Obentou::Screen::PLACEMENT_COUNT_LIMIT, screen.placements.size
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    feed("\e[?2J" * 500)
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1
    feed("\e[1;2H\ePq\"1;1;4;6#1~\e\\\e[?2J")
    assert_true(screen.placements.all? { |placement| placement.col.even? && placement.cols == 1 })
  end

  # -- Without protected text --------------------------------------------------

  data(:mode, [0, 1, 2])
  data(:final, %w[J K])
  data(:position, ["", "\e[2;1H", "\e[2;4H", "\e[2;10H", "\e[H"])
  test "selective erasing does the same as erasing when nothing in the range is protected" do
    text = "#{"0弁3456弁9" * 3}ab"
    plain, selective = ["", "?"].map do |prefix|
      build_terminal(rows: 4).tap do |terminal|
        terminal.feed("\e]133;A\a$ \e]133;B\als\r\n\e]133;C\a\e[H#{text}#{data[:position]}\e[45m")
        terminal.feed("\e[#{prefix}#{data[:mode]}#{data[:final]}")
      end
    end
    assert_equal(*[plain, selective].map { |terminal| state(terminal) })
  end

  test "selective erasing forgets the history" do
    feed("#{"a\r\n" * 9}\e[?3J")
    assert_empty screen.history
  end

  private

  def state(terminal)
    rows = terminal.screen.lines.map { |line| [line.chars, line.styles, line.wrapped, line.gap?] }
    [rows, terminal.screen.position, terminal.commands.map { |command| [command.prompt, command.output] }]
  end
end
