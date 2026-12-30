# frozen_string_literal: true

require "test_helper"

# Feeds random sequences and checks what must hold for any input.
class TerminalFuzzTest < Test::Unit::TestCase
  TOKENS = [
    *"\e[]?;19hlmHJKrSTLMP@Xb弁\u0301\n\r\t".chars, "\e[?1049h", "\e[?1049l", "\e[2;3r", "\e[r", "\e[4h",
    "\e[?7l", "\e[?7h", "abc", "👨‍👩‍👧", "\ec", "\e[3J", "\eM", "\e[?6h", "\e[?6l", "\e7", "\e8", "\e#8", "\e[!p", "\eH",
    "\u0084", "\u0085", "\u0088", "\u008D", "\u0090", "\u0098", "\u009B", "\u009C", "\u009D", "é",
    "\e[I", "\e[?1000h", "\e[?1003l", "\e(0", "\e(B_", "\e]8;;http://a.b\a", "\e]2;title\e\\", "\e]11;?\u009C",
    "\u{D7B0}", "ก", "\u0E49", "\u0E33", "a\uFE0F",
    "❤", "\uFE0F", "\u200D", "🇧", "\u0600",
    "\u261D", "\u{1F3FD}", "\uFF76", "\uFF9E", "\u0915\u094D", "\u0937", "\xFF", "\xE0\x80", "\xE5",
    "\e[?47h", "\e[?47l", "\e[?1047l", "\e[2e", "\e[1;2T", "\eZ", "\u009A", "\e[22;1t", "\e[23t", "\e]2;a\nb\a",
    "\e]4;foo;red\a", "\e]104;\a", "\e]12;Dark Green\a", "\e[?1;3S",
    "\ePq#1;2;100;0;0#1!16~-!16~\e\\", "\ePq\"1;1;24;48#1~\e\\", "\e_Ga=T,s=1,v=1,c=3,r=2,q=2;AAAAAA==\e\\",
    "\u0301" * 40, "e#{"\u0301" * 40}",
    "\e*0", "\e+0", "\en", "\eo", "\eN", "\eO", "\u008E", "\e-A", "\e(%5", "\u2028", "\e[99b", "\e[?1047h",
    "\e[2;2H", "\e[1J", "\e[1K", "\e[2X", "\e_Ga=T,s=1,v=1,c=3,r=3,C=1,q=2;AAAAAA==\e\\", "\e]7;file://h/%00%FF\a",
    "\e[2^", "\e[0T", "\e[1:2H", "\e[?6:7h", "\e[1:2;38;5:1m", "\x1A", "\e]02;b\a", "\u102C", "\u302E", "弁\e[99b",
    "\e[44m", "\e[?1048h", "\e_Ga=T,s=1,v=1,q=2,m=1;AAAA\e\\",
    "\e]133;A\a", "\e]133;A;cl=line\a$ ", "\e]133;B\a", "\e]133;C\a", "\e]133;D;1\a", "\e]133;A;k=s\a", "\e[2;4r",
    "\e]133;A\a$ \e]133;B\als\r\n\e]133;C\a", "\e]133;D\a\e]133;A\a\e]133;B\aa\nb\r\n\e]133;C\aout\r\n",
    "\e[L", "\e[M", "\e[S", "\e[T", "\n\n\n", "\e[>5u", "\e[<u", "\e[=3;2u", "\e[?u", "\e[?1016h", "\e[?2027l",
    "\e[?2031h", "\e[?2048h", "\e[?996n", "\eP$qm\e\\", "\eP$q q\e\\", "\eP$q", "\eP+q544E;zz\e\\", "\eP+q",
    "\e]9;hi\a", "\e]9;4;1;50\a", "\e]9;4;0\a", "\e]9;4;2\a", "\e]777;notify;a;b\a", "\e]99;i=1:d=0;a\a",
    "\e]99;i=1:e=1:p=body;/w==\a", "\e]99;p=?;\a",
    "\e[?5h", "\e[?5l", "\e[?5;6;7;47;1000;1006;1048s", "\e[?5;6;7;47;1000;1006;1048r", "\e[?1049r", "\e[?s", "\e[1;1r",
    "\e]11;gray50\a", "\e]110\a",
    "\e[J", "\e[2J", "\r\e[K", "\e[2K", "\e[H\e[2J\e[3J", "\e]133;A;k=r\a[r]\e]133;B\a", "\e]133;A;k=c\a> ",
    "\e]133;A;click_events=1\a> ls", "\e]133;C;cmdline_url=ls\a", "\e]133;C;cmdline_url=a%0Ab\a",
    "\e]133;C;cmdline_url=%FF%\a",
    "\e(A#", "\e[1\"q", "\e[1\"qa弁b", "\e[0\"q", "\e[?J", "\e[?1J", "\e[?2J", "\e[?K", "\e[?1K", "\e[?2K",
    "\e]133;A\a\e]133;C\aa\ecb", "\ec\e]133;D;1\a",
    "\eP$q\"q\e\\", "\e]52;c\a", "\e[2@", "\e[2P", "\e[99P", "\e[4h❤", "\e[4l",
    " 🏽", "🏽\u200D", "\e[99T", "\e[99L", "\e[99M", "e\u0301\e[30b",
    "\e[5C\e]133;C\a", "\e[9C\e]133;D\a", "\e]133;A\a$ \e]133;B\a\e[3C\e]133;C\a\e[2C",
    "\e[?69h", "\e[?69h\e[2;4s", "\e[?69h\e[3;9s\e[H", "\e[2;5s", "\e[s", "\e[?69l", "\e[?69s", "\e[?69r", "\eP$qs\e\\",
    "\e[88$x", "\e[88;2;2;3;4$x", "\e[233;1;3;9;3$x", "\e[7$x", "\e[$z", "\e[1;2;2;3$z", "\e[1;3;4;9${", "\e[${",
    "\e[1;1;2;3;1;2;2;1$v", "\e[2;2;9;9;1;1;1;1$v", "\e[1;1;9;5;1;1;2;1$v", "\e[3;3;1;1$v", "\e[$v",
    "\e[>4;2m", "\e[>4m", "\e[>4n", "\e[?4m", "\e[>m",
    "\e]8133;C;%1;ls%20-l;/a\a", "\e]8133;C;%2;%FF%0A;%\a", "\e]8133;D;%1;1\a", "\e]8133;D;%2\a", "\e]8133;C;x\a"
  ].freeze

  # Text with one of these can reset the program, or change its screen or modes.
  CHANGES_PROGRAM = /\ec|\e\[\?[\d;]*[hlr]/

  test "random input keeps the grid consistent" do
    150.times { |seed| run_seed(seed) }
  end

  test "sequences do the same when they arrive in pieces" do
    100.times do |seed|
      random = Random.new(seed)
      size = { cols: random.rand(2..12), rows: random.rand(1..6), history_limit: 5 }
      whole, pieces = Array.new(2) { Obentou::Terminal.new(**size) }
      # Text is left out, since a cluster can end in another way when it is cut.
      tokens = TOKENS.select { |token| token.start_with?("\e") }
      60.times do
        token = tokens.sample(random:)
        whole.feed(token)
        token.each_byte { |byte| pieces.feed(byte.chr) }
        assert_equal cells(whole.screen), cells(pieces.screen), "seed #{seed} #{token.dump}"
      end
    end
  end

  test "any terminal can be shown again" do
    300.times do |seed|
      random = Random.new(seed)
      size = { cols: random.rand(2..12), rows: random.rand(1..6) }
      terminal = Obentou::Terminal.new(**size, history_limit: 50)
      40.times do
        terminal.feed(TOKENS.sample(random:))
        assert_shown_again(terminal, size, "seed #{seed}")
      end
    end
  end

  test "any text can be shown again" do
    300.times do |seed|
      random = Random.new(seed)
      terminal = Obentou::Terminal.new(cols: random.rand(1..12), rows: random.rand(1..6),
                                       history_limit: random.rand(0..10))
      terminal.on_reply { flunk "seed #{seed}" }
      terminal.on_event { flunk "seed #{seed}" }
      terminal.restore(*Array.new(2) { Array.new(random.rand(0..20)) { TOKENS.sample(random:).b }.join })
      assert_true consistent?(terminal.screen), "seed #{seed}"
      assert_equal 0, terminal.screen.x, "seed #{seed}"
    end
  end

  private

  def run_seed(seed)
    random = Random.new(seed)
    size = -> { [random.rand(1..12), random.rand(1..6)] }
    cols, rows = size.call
    terminal = Obentou::Terminal.new(cols:, rows:, history_limit: random.rand(0..10))
    terminal.set_cell_size(4, 6)
    terminal.on_reply { |bytes| assert_true bytes.valid_encoding? }
    known = []
    200.times do
      step(terminal, random, size)
      assert_true consistent?(terminal.screen), "seed #{seed}"
      assert_equal terminal.mode?(:alternate), terminal.alternate?, "seed #{seed}"
      assert_equal terminal.mode?(:reverse_video), terminal.palette.reversed, "seed #{seed}"
      assert_true consistent_placements?(terminal.screen), "seed #{seed}"
      assert_true consistent_commands?(terminal), "seed #{seed}"
      known = (known | terminal.commands).last(12)
      assert_true consistent_texts?(terminal, known), "seed #{seed}"
      assert_true consistent_margins?(terminal.screen), "seed #{seed}"
      assert_true consistent_pane_commands?(terminal), "seed #{seed}"
    end
    assert_true resets?(terminal), "seed #{seed}"
  end

  def step(terminal, random, size)
    case random.rand(40)
    when 0, 1 then assert_marks_stay(terminal) { terminal.resize(*size.call) }
    when 2 then terminal.history_limit = random.rand(0..10)
    when 3 then display(terminal, TOKENS.sample(random:))
    when 4 then terminal.screen.clear_above_cursor
    when 5 then terminal.screen.linefeeds(random.rand(0..30))
    else terminal.feed(TOKENS.sample(random:))
    end
  end

  # A resize keeps the order of the positions of a command. While it has not
  # finished, they are in the grid and on their side of the cursor. Rows that have
  # left the history are not known any more.
  def assert_marks_stay(terminal)
    screen = terminal.instance_variable_get(:@primary)
    commands = [*screen.commands.last(3), screen.last_command].compact.uniq
    before = commands.map { |command| marks(screen, command) }
    oldest = screen.base - screen.history.size
    yield
    commands.zip(before) do |command, old|
      next unless screen.commands.include?(command) || command.equal?(screen.last_command)

      kept = old.zip(marks(screen, command)).select { |(row, _), _| row >= oldest }
      assert_true kept.all? { |_, (_, column)| column <= screen.cols }, kept.inspect unless command.finish
      kept.combination(2) do |(first, new_first), (second, new_second)|
        assert_true [0, first <=> second].include?(new_first <=> new_second), kept.inspect
      end
    end
  end

  # The positions of a command, and the cursor until it finishes.
  def marks(screen, command)
    cursor = [screen.base + screen.y, screen.position[0]] unless command.finish
    [command.prompt, command.input, command.output, command.finish, cursor].compact
  end

  # Reading changes nothing, and what was read looks the same in a new terminal.
  def assert_shown_again(terminal, size, message)
    before = state(terminal.screen)
    terminal.contents(limit: 3, prompt: false)
    kept = terminal.contents(limit: 50)
    assert_equal before, state(terminal.screen), message
    again = Obentou::Terminal.new(**size, history_limit: 100)
    again.restore(kept.history, kept.screen)
    assert_true consistent?(again.screen), message
    return if terminal.alternate?

    expected = shown_rows(terminal)
    assert_equal expected, shown_rows(again).first(expected.size), "#{message}: #{kept}"
  end

  # The background of a gap is not kept, as long as the wide character is there.
  def shown_rows(terminal)
    blank = [Obentou::Line::BLANK, Obentou::Style::DEFAULT]
    lines = terminal.screen.history + terminal.screen.lines
    rows = lines.zip(lines.drop(1)).map do |line, after|
      cells = line.chars.zip(line.styles.map { |style| style.with(flags: style.flags & ~Obentou::Style::MARKS) })
      line.gap? && after.spacer?(1) ? [*cells[...-1], blank] : cells
    end
    rows.pop while rows.any? && rows.last.all?(blank)
    rows
  end

  # A program on the alternate screen does not know about the text.
  def display(terminal, text)
    before = state(terminal.screen) if terminal.alternate? && !text.b.match?(CHANGES_PROGRAM)
    terminal.display(text)
    assert_equal before, state(terminal.screen), text.inspect if before
  end

  # The first byte ends a sequence that is not complete.
  def resets?(terminal)
    ["\x18\ec", "\e[?47h"].all? do |text|
      terminal.feed(text)
      like_new?(terminal.screen)
    end
  end

  # Only a command that runs outlives a reset, but its prompt and output do not.
  def like_new?(screen)
    command = screen.last_command
    state(screen) == state(Obentou::Screen.new(cols: screen.cols, rows: screen.rows)) &&
      (command.nil? || (command.running? && command.output_cut? && command.output == [0, 0]))
  end

  def cells(screen)
    [screen.position, screen.left, screen.right, screen.base,
     screen.lines.map { |line| [line.chars, line.styles, line.wrapped, line.gap?] }]
  end

  def state(screen)
    lines = screen.lines.map { |line| [line.chars, line.styles, line.wrapped, line.gap?] }
    [screen.position, screen.saved_position, screen.base, screen.top, screen.bottom, screen.left, screen.right,
     screen.scroll_offset,
     screen.autowrap, screen.history, screen.placements, screen.commands, lines]
  end

  def consistent_margins?(screen)
    screen.left < screen.right && screen.right < screen.cols && screen.top <= screen.bottom &&
      screen.bottom < screen.rows
  end

  def consistent_pane_commands?(terminal)
    commands = terminal.pane_commands
    running = commands.select(&:running?).map(&:pane)
    running.uniq == running && commands.all? do |command|
      [command.text, command.cwd].compact.all? { |text| clean?(text) } && terminal.output_of(command).nil?
    end
  end

  def consistent?(screen)
    screen.history.size <= screen.history_limit && (!screen.pending_wrap || screen.x == screen.row_end - 1) &&
      screen.lines.size == screen.rows && screen.visible_lines.size == screen.rows &&
      screen.x.between?(0, screen.cols - 1) && screen.y.between?(0, screen.rows - 1) &&
      !screen.lines.last.wrapped && screen.lines.all? { |line| consistent_line?(line, screen.cols) }
  end

  def consistent_placements?(screen)
    lines = ((screen.base - screen.history.size)...(screen.base + screen.rows))
    screen.placements.size <= Obentou::Screen::PLACEMENT_COUNT_LIMIT &&
      screen.placements.all? { |placement| placement.covers?(lines) && placement.width.positive? }
  end

  def consistent_commands?(terminal)
    screen = terminal.screen
    prompts = screen.commands.map(&:prompt)
    return prompts.empty? if terminal.alternate?

    ends = screen.commands.map { |command| [command.input, command.output, command.finish].compact.max || [0, 0] }
    lines = ((screen.base - screen.history.size)...(screen.base + screen.rows))
    prompts.all? { |row, _| lines.cover?(row) } && prompts.sort == prompts &&
      ends.zip(prompts.drop(1)).all? { |last, following| following.nil? || (last <=> following) <= 0 }
  end

  # +known+ also has commands that are gone.
  def consistent_texts?(terminal, known)
    current = terminal.commands
    current.uniq.size == current.size && current.all?(&:output) && known.all? do |command|
      text = terminal.text_of(command)
      output = terminal.output_of(command)
      lines = terminal.text_of(command, lines: true)
      shown = [text, lines&.delete("\n"), output&.delete("\n")].compact
      lines.nil? == text.nil? && shown.all? { |part| clean?(part) } &&
        (current.include?(command) || (text.nil? && output.nil?))
    end
  end

  def clean?(text) = text.encoding == Encoding::UTF_8 && text.valid_encoding? && !text.match?(/\p{Cc}/)

  def consistent_line?(line, cols)
    orphan = (0...cols).any? { |x| line.spacer?(x) && (x.zero? || [0, 32].include?(line.chars[x - 1])) }
    long = line.chars.any? { |char| char.is_a?(String) && char.length > Obentou::Line::CODEPOINT_LIMIT }
    line.chars.size == cols && line.styles.size == cols && line.styles.none?(&:nil?) && !orphan && !long
  end
end
