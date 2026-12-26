# frozen_string_literal: true

require "test_helper"

# Repeating a character (REP) does the same as writing it as many times.
class TerminalRepeatTest < Test::Unit::TestCase
  include TerminalHelpers

  ROWS = 5
  SIXEL = "\ePq\"1;1;16;24#1~\e\\"
  KITTY = "\e_Ga=T,f=32,s=1,v=1,c=4,r=4,C=1,q=2;AAAAAA==\e\\"
  TEXT = "\e[42m#{"0123弁56789漢" * 7}\e[m".freeze
  SHELL = "\e[H\e]133;A\a$ \e]133;B\als\r\n\e]133;C\aout\r\n\e]133;D;0\a\e]133;A\a$ \e]133;B\ax"
  SETUPS = {
    "an empty screen" => "",
    "text" => TEXT,
    "a style" => "#{TEXT}\e[1;31;44m",
    "protected cells" => "\e[1\"q#{TEXT}\e[0\"q",
    "a protected character" => "#{TEXT}\e[1\"q",
    "insert mode" => "#{TEXT}\e[44m\e[4h",
    "no automatic wrapping" => "#{TEXT}\e[?7l",
    "insert mode and no automatic wrapping" => "#{TEXT}\e[4h\e[?7l",
    "a region at the top" => "#{TEXT}\e[1;3r",
    "a region at the bottom" => "#{TEXT}\e[44m\e[3;5r",
    "a region and insert mode" => "#{TEXT}\e[2;4r\e[4h",
    "a sixel" => "#{TEXT}\e[2;3H#{SIXEL}",
    "a sixel at the edge" => "#{TEXT}\e[1;4H#{SIXEL}",
    "a sixel and a region" => "#{TEXT}\e[2;3H#{SIXEL}\e[1;3r",
    "a sixel and insert mode" => "#{TEXT}\e[2;3H#{SIXEL}\e[4h",
    "a kitty image" => "#{TEXT}\e[2;3H#{KITTY}",
    "commands" => SHELL,
    "the alternate screen" => "#{TEXT}\e[?1049h#{TEXT}"
  }.freeze
  # What follows finds out about the cursor and about the last character.
  AFTER = ["", "x", "\u0301", "弁"].freeze

  def build(cols, text)
    terminal = build_terminal(cols:, rows: ROWS, history_limit: 8, clock: -> { 0 })
    terminal.set_cell_size(4, 6)
    terminal.feed(text)
    terminal
  end

  def state(screen)
    [screen.position, screen.x, screen.pending_wrap, screen.base, screen.top, screen.bottom,
     (screen.history + screen.lines).map { |line| [line.chars, line.styles, line.wrapped, line.gap?] },
     screen.history.size, covered(screen),
     [*screen.commands, screen.last_command].compact.map do |command|
       [command.prompt, command.input, command.output, command.finish, command.input_cut?, command.output_cut?]
     end]
  end

  # Cutting an image once or many times makes other pieces of the same cells.
  def covered(screen)
    cells = screen.placements.flat_map do |placement|
      rows = (placement.row..placement.last_row).to_a
      rows.product((placement.col...(placement.col + placement.cols)).to_a, [placement.erasable])
    end
    cells.sort_by(&:to_s)
  end

  # Larger counts leave out what would only scroll away: see Csi#visible_count.
  def counts(cols, width)
    row = cols / width
    [1, row - 1, row, row + 1, (row * 2) + 1, (row * ROWS) - 1, row * ROWS, row * (ROWS + 1)].select(&:positive?).uniq
  end

  data(SETUPS)
  test "a repeated character is like many single ones with" do |text|
    [["a", 1], ["弁", 2], ["e\u0301", 1], ["👩\u200D💻", 2]].product([2, 7, 8], [1, 4]) do |(char, width), cols, row|
      [1, cols - 1, cols].uniq.product(counts(cols, width)) do |col, count|
        single, repeated = Array.new(2) { build(cols, "#{text}\e[#{row};#{col}H") }
        single.feed(char * (count + 1))
        repeated.feed("#{char}\e[#{count}b")
        AFTER.each do |after|
          # A mark that comes right after the text joins its last character.
          single.feed("\e[m#{after}")
          repeated.feed("\e[m#{after}")
          assert_equal state(single.screen), state(repeated.screen), [char, cols, row, col, count, after].inspect
        end
      end
    end
  end

  # The image stays as high as it was when the screen gets smaller.
  test "repeated characters replace an image that comes from below the screen" do
    single, repeated = Array.new(2) do
      build(8, "\e[2;3H#{SIXEL}\e[2;7H").tap do |terminal|
        terminal.resize(8, 2)
        assert_equal 4, terminal.screen.placements.last.last_row
      end
    end
    single.feed("a" * 13)
    repeated.feed("a\e[12b")
    assert_equal state(single.screen), state(repeated.screen)
  end

  test "repeated rows are lines of their own" do
    terminal = build(8, "a\e[39b\e[2;3Hx\e[4;1H\e[K")
    assert_equal ["aaaaaaaa", "aaxaaaaa", "aaaaaaaa", "", "aaaaaaaa"], screen_text(terminal)
  end

  test "repeated rows are drawn again" do
    terminal = build(8, "")
    terminal.screen.lines.each { |line| line.cache = :old }
    terminal.feed("a\e[39b")
    assert_equal([nil] * ROWS, terminal.screen.lines.map(&:cache))
  end
end
