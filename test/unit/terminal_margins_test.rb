# frozen_string_literal: true

require "test_helper"

# Side margins (DECLRMM and DECSLRM). Programs such as tmux scroll one of the
# panes that are next to each other with them.
class TerminalMarginsTest < Test::Unit::TestCase
  include TerminalHelpers

  # Rows of different letters, with the margins at the columns 3 to 6.
  LETTERS = "\e[Habcdefgh\e[2;1Hijklmnop\e[3;1Hqrstuvwx\e[4;1HABCDEFGH"
  MARGINS = "\e[?69h\e[3;6s"

  setup { @terminal = build_terminal(cols: 8, rows: 4) }

  def feed(text) = @terminal.feed(text)
  def screen = @terminal.screen
  def text = screen_text(@terminal)

  data("the first line of a region" => ["\e[H\e[S", "\e[4;3H\n"],
       "a line feed at the bottom" => ["", "\e[4;3H\n"],
       "IND" => ["", "\e[4;6H\eD"],
       "SU, wherever the cursor is" => ["", "\e[1;1H\e[S"],
       "DL at the first row" => ["", "\e[1;3H\e[M"])
  test "scrolls up only between the margins with" do |(_, sequence)|
    feed("#{LETTERS}#{MARGINS}#{sequence}")
    assert_equal %w[abklmngh ijstuvop qrCDEFwx], text.first(3)
    assert_equal "AB    GH", text[3]
    assert_empty screen.history
    assert_equal 0, screen.base
  end

  data("RI" => "\e[1;3H\eM", "SD" => "\e[8;8H\e[T", "IL at the first row" => "\e[1;6H\e[L")
  test "scrolls down only between the margins with" do |sequence|
    feed("#{LETTERS}#{MARGINS}#{sequence}")
    assert_equal ["ab    gh", "ijcdefop", "qrklmnwx", "ABstuvGH"], text
  end

  data("IND left of them" => ["\e[4;2H\eD", [1, 3]], "IND right of them" => ["\e[4;7H\eD", [6, 3]],
       "RI" => ["\e[1;7H\eM", [6, 0]], "IL" => ["\e[2;2H\e[L", [1, 1]], "DL" => ["\e[2;7H\e[M", [6, 1]],
       "ICH" => ["\e[2;2H\e[@", [1, 1]], "DCH" => ["\e[2;7H\e[P", [6, 1]])
  test "outside of the margins, nothing happens with" do |(sequence, position)|
    feed("#{LETTERS}#{MARGINS}#{sequence}")
    assert_equal %w[abcdefgh ijklmnop qrstuvwx ABCDEFGH], text
    assert_equal position, cursor(@terminal)
  end

  test "both kinds of margins limit a scroll" do
    feed("#{LETTERS}#{MARGINS}\e[2;3r\e[S")
    assert_equal ["abcdefgh", "ijstuvop", "qr    wx", "ABCDEFGH"], text
    feed("\e[2;4H\e[9L")
    assert_equal ["abcdefgh", "ij    op", "qr    wx", "ABCDEFGH"], text
    assert_equal [2, 1], cursor(@terminal)
  end

  data("ICH" => ["\e[2;4H\e[2@", "ijk  lop"], "DCH" => ["\e[2;4H\e[2P", "ijkn  op"],
       "a large ICH" => ["\e[2;4H\e[99@", "ijk   op"], "a large DCH" => ["\e[2;4H\e[99P", "ijk   op"],
       "insert mode" => ["\e[4h\e[2;4HXY", "ijkXYlop"], "insert mode from the left" => ["\e[4h\e[2;2HXYZ", "iXYZklop"],
       "the same without wrapping" => ["\e[4h\e[?7l\e[2;2HXYZ", "iXYZklop"],
       "text over a margin" => ["\e[2;2HXYZ", "iXYZmnop"],
       "ECH" => ["\e[2;4H\e[9X", "ijk"], "EL" => ["\e[2;4H\e[K", "ijk"], "EL before" => ["\e[2;4H\e[1K", "    mnop"])
  test "a row after" do |(sequence, row)|
    feed("#{LETTERS}#{MARGINS}#{sequence}")
    assert_equal row, text[1]
  end

  test "the new cells have the background of the style" do
    feed("#{LETTERS}#{MARGINS}\e[44m\e[S\e[2;3H\e[@")
    row = screen.lines[3].styles.map(&:bg)
    assert_equal [nil, nil, 4, 4, 4, 4, nil, nil], row
    assert_equal 4, style_at(@terminal, 2, 1).bg
  end

  data("inside" => ["\e[2;5HWXYZ", "ijklWXop", "qrYZuvwx", [4, 2]],
       "from the left of them" => ["\e[2;1H123456789", "123456op", "qr789vwx", [5, 2]],
       "right of them, up to the last column" => ["\e[2;7HWXYZ", "ijklmnWX", "qrYZuvwx", [4, 2]])
  test "text wraps to the left margin when it starts" do |(sequence, first, second, position)|
    feed("#{LETTERS}#{MARGINS}#{sequence}")
    assert_equal [first, second], text[1, 2]
    assert_equal position, cursor(@terminal)
    assert_true screen.lines.none?(&:wrapped)
  end

  test "a wrap at the bottom scrolls, and stays pending until then" do
    feed("#{LETTERS}#{MARGINS}\e[4;5HWX")
    assert_equal [5, 3], cursor(@terminal)
    assert_true screen.pending_wrap
    feed("Y")
    assert_equal %w[abklmngh ijstuvop qrCDWXwx ABY], [*text.first(3), text[3][0, 3]]
    assert_equal "GH", text[3][6, 2]
  end

  test "without automatic wrapping, text stays at the right margin" do
    feed("#{LETTERS}#{MARGINS}\e[?7l\e[2;5HWXYZ")
    assert_equal "ijklWZop", text[1]
  end

  test "a wide character that does not fit goes to the next row" do
    feed("#{LETTERS}#{MARGINS}\e[2;6H一")
    assert_equal %w[ijklmnop qr一uvwx], text[1, 2]
  end

  data("without insert mode" => ["", "ijklmnop"], "in insert mode" => ["\e[4h", "ijklmnop"])
  test "a character at the right margin that becomes wide leaves the row as it was" do |(mode, row)|
    feed("#{LETTERS}#{MARGINS}#{mode}\e[2;6H❤")
    feed("\uFE0F")
    assert_equal row, text[1]
    assert_equal "❤\uFE0F", text[2][2, 2]
  end

  data("CR inside" => ["\e[2;5H\r", [2, 1]], "CR left of them" => ["\e[2;2H\r", [0, 1]],
       "CR right of them" => ["\e[2;8H\r", [2, 1]], "BS at the margin" => ["\e[2;3H\b", [2, 1]],
       "BS left of them" => ["\e[2;2H\b\b", [0, 1]], "CUB inside" => ["\e[2;5H\e[9D", [2, 1]],
       "CUB left of them" => ["\e[2;2H\e[9D", [0, 1]], "CUF inside" => ["\e[2;4H\e[9C", [5, 1]],
       "CUF from the left" => ["\e[2;1H\e[9C", [5, 1]], "CUF right of them" => ["\e[2;7H\e[9C", [7, 1]],
       "HT inside" => ["\e[2;4H\t", [5, 1]], "HT right of them" => ["\e[2;7H\t", [7, 1]],
       "CBT" => ["\e[2;5H\e[Z", [0, 1]], "CNL" => ["\e[1;5H\e[E", [2, 1]], "CPL" => ["\e[3;5H\e[F", [2, 1]],
       "CUP" => ["\e[2;8H", [7, 1]], "CHA" => ["\e[2;5H\e[G", [0, 1]], "NEL" => ["\e[1;5H\eE", [2, 1]])
  test "the cursor after" do |(sequence, position)|
    feed("#{MARGINS}#{sequence}")
    assert_equal position, cursor(@terminal)
  end

  data("the first position" => ["\e[H", [2, 1], "1;1"], "a position" => ["\e[2;3H", [4, 2], "2;3"],
       "one that is too far" => ["\e[99;99H", [5, 2], "2;4"], "CHA" => ["\e[2G", [3, 1], "1;2"],
       "VPA" => ["\e[1;2H\e[2d", [3, 2], "2;2"], "new margins" => ["\e[2;5s", [1, 1], "1;1"],
       "HPR" => ["\e[9a", [5, 1], "1;4"])
  test "origin mode counts from the margins:" do |(sequence, position, report)|
    feed("#{MARGINS}\e[2;3r\e[?6h#{sequence}\e[6n")
    assert_equal position, cursor(@terminal)
    assert_equal "\e[#{report}R", @replies
  end

  data("both" => ["3;6", "3;6"], "none" => ["", "1;8"], "zeros" => ["0;0", "1;8"], "only the left one" => ["3", "3;8"],
       "one that is too far" => ["3;99", "3;8"], "the same column" => ["4;4", "2;5"], "a wrong order" => ["6;3", "2;5"])
  test "margins that are set with" do |(params, margins)|
    feed("\e[?69h\e[2;5s\e[3;3H\e[#{params}s\eP$qs\e\\")
    assert_equal "\eP1$r#{margins}s\e\\", @replies
    assert_equal margins == "2;5" ? [2, 2] : [0, 0], cursor(@terminal)
  end

  data("its mode" => "\e[?69l", "a soft reset" => "\e[!p", "a full reset" => "\ec", "DECALN" => "\e#8",
       "no parameters" => "\e[s")
  test "the margins end with" do |sequence|
    feed("#{MARGINS}#{sequence}\eP$qs\e\\")
    assert_equal "\eP1$r1;8s\e\\", @replies
  end

  test "the margins end with a resize, and the mode stays" do
    feed(MARGINS)
    @terminal.resize(9, 4)
    feed("\eP$qs\e\\\e[?69$p\e[?69l\e[?69$p")
    assert_equal "\eP1$r1;9s\e\\\e[?69;1$y\e[?69;2$y", @replies
  end

  test "without the mode, the sequence saves the cursor" do
    feed("\e[2;3H\e[s\e[H\e[3;6s\e[4;4H\e[u")
    assert_equal [0, 0], cursor(@terminal)
    assert_equal [0, 7], [screen.left, screen.right]
  end

  test "no wrap is pending where the right margin was" do
    feed("#{MARGINS}\e[2;6HX\e[?69lY")
    assert_equal "     Y", text[1]
  end

  test "a pending wrap at the margin is saved with the cursor" do
    feed("#{MARGINS}\e[2;6HX\e7\e[H\e8Y")
    assert_equal ["     X", "  Y"], text[1, 2]
  end

  test "the alternate screen takes over the margins" do
    feed("#{MARGINS}\e[?1049h\e[2;6HXY")
    assert_equal ["     X", "  Y"], text[1, 2]
    feed("\e[?69l\e[?1049l")
    assert_equal [0, 7], [screen.left, screen.right]
  end

  test "the sequences can arrive in pieces" do
    "#{LETTERS}\e[?69h\e[s\e[3;6s\e[S\e[?69l".each_char { |char| feed(char) }
    assert_equal %w[abklmngh ijstuvop qrCDEFwx], text.first(3)
  end

  test "wide characters that a margin cuts become blanks when the rows move" do
    feed("\e[2;2H一\e[2;6H二\e[3;3H三四#{MARGINS}\e[S")
    assert_equal ["", "  三四", "", ""], text
    assert_true(screen.lines.all? { |line| line.chars.none?(Obentou::Line::SPACER) || line.text.include?("三") })
  end

  test "rows that move in part do not continue in others any more" do
    feed("0123456789abcdefghijk")
    assert_equal 2, screen.lines.count(&:wrapped)
    feed("#{MARGINS}\e[S")
    assert_equal 0, screen.lines.count(&:wrapped)
  end

  data("none" => ["", true], "a region at the top" => ["\e[1;2r", true], "a region below it" => ["\e[2;3r", false],
       "side margins" => [MARGINS, false])
  test "whether rows get into the history with" do |(margins, expected)|
    feed(margins)
    assert_equal expected, screen.scrolls_into_history?
  end

  test "changed rows are drawn again" do
    feed("#{LETTERS}#{MARGINS}\e[2;4r")
    screen.lines.each { |line| line.cache = :old }
    feed("\e[S")
    assert_equal [:old, nil, nil, nil], screen.lines.map(&:cache)
  end

  test "commands, the selection and the history stay" do
    rows = nil
    feed("\e]133;A\a$ \e]133;B\als\r\n\e]133;C\aa\r\nb")
    screen.follower = Object.new.tap { |follower| follower.define_singleton_method(:move) { rows = :moved } }
    feed("#{MARGINS}\e[9S\e[T\e[1;3H\e[L\e[M#{"\n" * 9}")
    assert_nil rows
    command = @terminal.last_command
    assert_equal [[0, 0], [1, 0]], [command.prompt, command.output]
    assert_empty screen.history
  end

  def place(row, col, cols, erasable: false)
    image = Obentou::Graphics::Image.new(width: cols, height: 1, channels: 4, pixels: "\0" * 4 * cols)
    Obentou::Graphics::Placement.new(image:, row:, col:, cols:, rows: 1, width: cols, height: 1, erasable:)
                                .tap { |placement| screen.placements << placement }
  end

  data("kitty" => false, "sixel" => true)
  test "images that are between the margins move with the text, and others stay:" do |erasable|
    inside = place(2, 2, 4, erasable:)
    left = place(2, 1, 2, erasable:)
    right = place(2, 5, 2, erasable:)
    feed("#{MARGINS}\e[S")
    assert_equal([[1, 2], [2, 1], [2, 5]], [inside, left, right].map { |placement| [placement.row, placement.col] })
    feed("\e[2S")
    assert_equal([[2, 1], [2, 5]], screen.placements.map { |placement| [placement.row, placement.col] })
  end

  test "a terminal between margins behaves like one of that size" do
    tokens = [*"abc弁\u0301\n\r\b\t".chars, "abcd", "弁弁", "e\u0301", "❤", "\uFE0F", "🇧", "👨‍👩‍👧", "\u0E33",
              "\e[?7l", "\e[?7h", "\e[4h", "\e[4l", "\e[2;3H", "\e[9;9H", "\e[H", "\eM", "\eD", "\eE", "\e[A", "\e[2B",
              "\e[2C", "\e[3D", "\e[2@", "\e[P", "\e[9P", "\e[L", "\e[2L", "\e[M", "\e[9M", "\e[S", "\e[2T", "\e[b",
              "\e[30b", "\e[7b", "\e[X", "\e[2;3r", "\e[r", "\e7", "\e8", "\e[3G", "\e[2d", "\e[44m", "\e[m", "\e#"]
    200.times do |seed|
      random = Random.new(seed)
      cols = random.rand(2..9)
      rows = random.rand(1..5)
      small = Obentou::Terminal.new(cols:, rows:)
      # Tabs have to stop at the same columns, and the regions to end there.
      large = Obentou::Terminal.new(cols: cols + 8 + random.rand(0..2), rows:)
      small.feed("\e[?6h\e7")
      large.feed("\e[?69h\e[9;#{8 + cols}s\e[?6h\e7")
      80.times do
        token = tokens.sample(random:)
        [small, large].each { |terminal| terminal.feed(token) }
        assert_same_pane(small.screen, large.screen, "seed #{seed} #{token.dump}")
      end
    end
  end

  def assert_same_pane(small, large, message)
    cells = small.lines.map { |line| [line.chars, line.styles] }
    pane = large.lines.map { |line| [line.chars[8, small.cols], line.styles[8, small.cols]] }
    assert_equal cells, pane, message
    assert_equal [small.x + 8, small.y, small.pending_wrap], [large.x, large.y, large.pending_wrap], message
    assert_true large.lines.all? { |line| line.text(0, 8).strip.empty? }, message
    assert_empty large.history, message
  end
end
