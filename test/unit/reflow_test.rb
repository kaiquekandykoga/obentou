# frozen_string_literal: true

require "test_helper"

class ReflowTest < Test::Unit::TestCase
  include TerminalHelpers

  # Joins the rows of the only paragraph of a terminal, like a selection does.
  def paragraph(terminal)
    lines = terminal.screen.history + terminal.screen.lines
    lines.map { |line| line.text(0, line.gap? ? line.size - 1 : line.size) }.join.rstrip
  end

  test "any text survives any number of resizes and continues where it ended" do
    200.times do |seed|
      random = Random.new(seed)
      text = "#{Array.new(random.rand(1..30)) { ["a", "b", " ", "弁"].sample(random:) }.join}."
      terminal = build_terminal(cols: random.rand(2..12), rows: random.rand(1..5))
      terminal.feed(text)
      5.times { terminal.resize(random.rand(2..12), random.rand(1..5)) }
      terminal.feed("!")
      assert_equal "#{text}!", paragraph(terminal), "seed #{seed}"
    end
  end

  test "maps a position in the gap to the wide character that did not fit" do
    terminal = build_terminal(cols: 5)
    terminal.feed("弁弁弁")
    reflow = Obentou::Reflow.new(terminal.screen.lines.first(2), 10)
    assert_equal [0, 4], reflow.locate(0, 4)
    assert_equal [0, 6], reflow.locate(1, 2)
  end

  test "maps rows below the source to rows below the result" do
    terminal = build_terminal(cols: 5)
    terminal.feed("abcde")
    reflow = Obentou::Reflow.new(terminal.screen.lines.first(1), 3)
    assert_equal [3, 2], reflow.locate(2, 2)
  end

  # A program can put a position into every row of one very long line.
  test "finds positions in a long paragraph fast" do
    rows = 20_000
    lines = Array.new(rows) { Obentou::Line.new(4).tap { |line| line.write(0, [97] * 4, Obentou::Style::DEFAULT) } }
    lines[..-2].each(&:wrap)
    reflow = Obentou::Reflow.new(lines, 3)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    located = Array.new(rows) { |row| reflow.locate(row, 1) }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
    assert_equal(Array.new(rows) { |row| ((row * 4) + 1).divmod(3) }, located)
  end
end
