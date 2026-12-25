# frozen_string_literal: true

require "test_helper"

# Many line feeds at once do the same as one after the other.
class ScreenLinefeedsTest < Test::Unit::TestCase
  include TerminalHelpers

  COLS = 10
  ROWS = 6
  STYLES = [Obentou::Style::DEFAULT, Obentou::Sgr.apply(Obentou::Style::DEFAULT, "41")].freeze
  COUNTS = [0, 1, 2, 3, ROWS - 1, ROWS, ROWS + 1, 11, 12, 13, 40].freeze
  TEXT = "#{"\n" * 9}\e[H#{%w[a bcdefghijkl 弁 m n].join("\r\n")}".freeze
  SIXEL = "\ePq\"1;1;16;24#1~\e\\"
  KITTY = "\e_Ga=T,f=32,s=1,v=1,c=4,r=4,C=1,q=2;AAAAAA==\e\\"
  SHELL = "\e[H\e]133;A\a$ \e]133;B\als\r\n\e]133;C\aout\r\n\e]133;D;0\a\e]133;A\a$ \e]133;B\ax"
  REGIONS = ["", "\e[1;4r", "\e[2;4r", "\e[3;6r", "\e[1;2r"].freeze
  SETUPS = {
    "text" => "", "a sixel" => "\e[2;3H#{SIXEL}", "a sixel at the end" => "\e[5;3H#{SIXEL}",
    "a kitty image" => "\e[2;3H#{KITTY}", "a kitty image that reaches over the margin" => "\e[4;3H#{KITTY}",
    "both images" => "\e[1;1H#{KITTY}\e[3;4H#{SIXEL}", "commands" => SHELL,
    "a running command" => "#{SHELL}\r\n\e]133;C\ay", "a pending wrap" => "\e[4;1H0123456789",
    "the alternate screen" => "\e[?1049hx\r\ny"
  }.freeze

  class Follower
    attr_reader :positions

    def initialize(base) = @positions = (0...ROWS).map { |row| [base + row, row] }
    def move = @positions = @positions.map { |position| position && yield(position) }
  end

  def build(text, limit, scrolled)
    terminal = build_terminal(cols: COLS, rows: ROWS, history_limit: limit, clock: -> { 0 })
    terminal.set_cell_size(4, 6)
    terminal.feed(TEXT + text)
    terminal.screen.scroll_viewport(scrolled)
    terminal.screen.follower = Follower.new(terminal.screen.base)
    terminal
  end

  def state(screen)
    [screen.position, screen.x, screen.pending_wrap, screen.base, screen.scroll_offset, screen.top, screen.bottom,
     (screen.history + screen.lines).map { |line| [line.chars, line.styles, line.wrapped, line.gap?] },
     screen.history.size, screen.placements.map { |placement| place(placement) },
     [*screen.commands, screen.last_command].compact.map { |command| marks(command) },
     screen.instance_variable_get(:@follower)&.positions]
  end

  # Cutting an image once or many times rounds in other ways.
  def place(placement)
    numbers = [*placement.source, placement.width, placement.height].map { |number| number.round(6) }
    [placement.row, placement.col, placement.rows, placement.cols, placement.erasable, numbers]
  end

  def marks(command)
    [command.prompt, command.input, command.output, command.finish, command.input_cut?, command.output_cut?]
  end

  # Yields two equal terminals: one after single line feeds, and one after all at once.
  def each_pair(text)
    REGIONS.product([1, 3, 6], [[0, 0], [4, 2], [12, 3], [50, 5]], COUNTS) do |region, row, (limit, scrolled), count|
      style = STYLES[count % 2]
      single, many = Array.new(2) { build("#{text}#{region}\e[#{row};4H", limit, scrolled) }
      count.times { single.screen.linefeed(style) }
      many.screen.linefeeds(count, style)
      yield single, many, [region, row, limit, count].inspect
    end
  end

  data(SETUPS)
  test "many line feeds are like single ones with" do |text|
    each_pair(text) { |single, many, name| assert_equal state(single.screen), state(many.screen), name }
  end

  test "a wrap stays pending without a line feed, and ends with one" do
    [0, 1, 20].each do |count|
      terminal = build_terminal
      terminal.feed("0123456789")
      terminal.screen.linefeeds(count)
      assert_equal count.zero?, terminal.screen.pending_wrap
    end
  end

  test "the style is the default one" do
    terminal = build_terminal(history_limit: 50)
    terminal.screen.linefeeds(20)
    assert_equal [Obentou::Style::DEFAULT], terminal.screen.history.flat_map(&:styles).uniq
  end

  test "every row can be changed on its own afterwards" do
    each_pair("") do |*terminals, name|
      states = terminals.map do |terminal|
        terminal.screen.history.each_with_index { |line, index| line.write(index % COLS, [65 + index], STYLES[1]) }
        terminal.resize(COLS - 3, ROWS + 20)
        (ROWS + 20).times { |row| terminal.feed("\e[#{row + 1};#{(row % 5) + 1}H#{row}") }
        state(terminal.screen)
      end
      assert_equal(*states, name)
    end
  end

  test "the rows of a full history have the width of the screen after a resize" do
    terminal = build_terminal(cols: COLS, rows: ROWS, history_limit: 8)
    [COLS, 4, 15].each do |cols|
      terminal.resize(cols, ROWS)
      2.times { terminal.screen.linefeeds(30) }
      lines = terminal.screen.history + terminal.screen.lines
      assert_equal [8 + ROWS, [cols]], [lines.uniq(&:object_id).size, lines.map(&:size).uniq]
    end
  end

  test "colored rows replace those of a full history" do
    terminal = build_terminal(history_limit: 8)
    [STYLES[1], STYLES[0], STYLES[1]].each do |style|
      terminal.screen.linefeeds(30, style)
      assert_equal [style], terminal.screen.history.flat_map(&:styles).uniq
    end
  end

  test "does not build the rows that the history cannot keep" do
    terminal = build_terminal(history_limit: 3)
    terminal.screen.linefeeds(10**12)
    assert_equal [3, (10**12) - 3], [terminal.screen.history.size, terminal.screen.base]
  end

  test "does not build rows without a history" do
    terminal = build_terminal(history_limit: 0)
    terminal.feed("\e[2;3r\e[3;1H")
    terminal.screen.linefeeds(10**12)
    assert_equal [0, 0], [terminal.screen.history.size, terminal.screen.base]
  end
end
