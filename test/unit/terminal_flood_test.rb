# frozen_string_literal: true

require "test_helper"

# A few bytes can ask for a change of the whole screen. A program, or a file shown
# with cat, can send them again and again.
class TerminalFloodTest < Test::Unit::TestCase
  include TerminalHelpers

  COLS = 200
  ROWS = 60
  BYTES = 4096

  # Computers differ in speed, so the time is compared with that of building the
  # same rows cell by cell. Another program can disturb one of the runs.
  def time_of
    Array.new(3) do
      GC.start
      started = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      yield
      Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - started
    end.min
  end

  def time_of_rows(count)
    time_of { count.times { Obentou::Line.new(COLS).write(0, [97] * COLS, Obentou::Style::DEFAULT) } }
  end

  def flood(before, sequence)
    terminal = build_terminal(cols: COLS, rows: ROWS)
    terminal.feed(before)
    text = sequence * (BYTES / sequence.bytesize)
    time_of { terminal.feed(text) }
  end

  data(
    "the alignment test" => ["", "\e#8", 0.25],
    "scrolling down" => ["", "\e[99T", 0.25],
    "inserting lines" => ["", "\e[99L", 0.25],
    "deleting lines" => ["", "\e[99M", 0.25],
    "scrolling a region down" => ["\e[2;50r", "\e[99T", 0.25],
    "a repeated character" => ["", "a\e[9999b", 1.8],
    "a repeated wide character" => ["", "一\e[9999b", 1.8],
    "a repeated character in a region" => ["\e[2;50r\e[9H", "a\e[9999b", 0.9],
    "a repeated character in insert mode" => ["\e[4h", "a\e[9999b", 1.8],
    "line feeds between side margins" => ["\e[?69h\e[2;150s\e[60;5H", "\n", 2],
    "scrolling between side margins" => ["\e[?69h\e[2;150s", "\e[99S", 1],
    "a repeated character between side margins" => ["\e[?69h\e[2;150s", "a\e[9999b", 5],
    "a rectangle that is filled" => ["", "\e[88$x", 1],
    "a rectangle that is erased" => ["", "\e[$z", 1],
    "a rectangle that is erased selectively" => ["\e[1\"qa\e[0\"q", "\e[${", 1],
    "a rectangle that is copied" => ["", "\e[$v", 2.5]
  )
  test "rows that are all alike are not built cell by cell for" do |(before, sequence, limit)|
    rows = BYTES / sequence.bytesize * ROWS
    assert_operator flood(before, sequence) / time_of_rows(rows), :<, limit
  end

  data("the alignment test" => "\e#8", "scrolling down" => "\e[99T", "inserting lines" => "\e[99L",
       "deleting lines" => "\e[99M", "inserting some lines" => "\e[3L", "deleting some lines" => "\e[3M",
       "scrolling down a bit" => "\e[2T")
  test "rows that stay are drawn again and continue nowhere after the alignment test" do
    terminal = build_terminal(cols: 5, rows: 4)
    terminal.feed("\e#8")
    terminal.screen.lines.each { |line| line.cache = :old }
    terminal.screen.lines[1].wrap
    terminal.feed("\e#8")
    assert_equal([[nil, false]] * 4, terminal.screen.lines.map { |line| [line.cache, line.wrapped] })
  end

  data("the alignment test" => ["\e#8", "EEEEE"], "inserting lines" => ["\e[9L", ""], "deleting lines" => ["\e[9M", ""],
       "lines with a background" => ["\e[41m\e[9L", ""])
  test "a row that was changed is replaced when it is repeated:" do |(change, text)|
    ["x", "\e[2@", "\e[2P", "\e[2X", "\e[K", "\e[?K", "\u0301", "\e[42m\e[2K"].each do |edit|
      terminal, expected = Array.new(2) { build_terminal(cols: 5, rows: 4) }
      terminal.feed("#{change}\e[H#{edit}\e[m\e[H#{change}")
      expected.feed(change)
      cells = [terminal, expected].map { |each| each.screen.lines.map { |line| [line.chars, line.styles] } }
      assert_equal cells[1], cells[0], edit.dump
      assert_equal [text] * 4, screen_text(terminal)
    end
  end

  test "every row is a line of its own after" do |change|
    terminal = build_terminal(cols: 5, rows: 4)
    terminal.feed("#{change}\e[H\e[Kabc")
    lines = terminal.screen.lines
    assert_equal 4, lines.uniq(&:object_id).size
    assert_equal "abc  ", lines[0].text
    assert_equal([change == "\e#8" ? "EEEEE" : " " * 5] * 3, lines.drop(1).map(&:text))
  end
end
