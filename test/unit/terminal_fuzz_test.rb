# frozen_string_literal: true

require "test_helper"

# Feeds random sequences and checks what must hold for any input.
class TerminalFuzzTest < Test::Unit::TestCase
  TOKENS = [
    *"\e[]?;19hlmHJKrSTLMP@Xb弁\u0301\n\r\t".chars, "\e[?1049h", "\e[?1049l", "\e[2;3r", "\e[r", "\e[4h",
    "\e[?7l", "\e[?7h", "abc", "👨‍👩‍👧", "\ec", "\e[3J", "\eM", "\e[?6h", "\e[?6l", "\e7", "\e8", "\e#8", "\e[!p", "\eH",
    "❤", "\uFE0F", "\u200D", "🇧", "\u0600",
    "\u0301" * 40, "e#{"\u0301" * 40}"
  ].freeze

  test "random input keeps the grid consistent" do
    150.times { |seed| run_seed(seed) }
  end

  private

  def run_seed(seed)
    random = Random.new(seed)
    size = -> { [random.rand(1..12), random.rand(1..6)] }
    cols, rows = size.call
    terminal = Obentou::Terminal.new(cols:, rows:, history_limit: random.rand(0..10))
    200.times do
      case random.rand(40)
      when 0, 1 then terminal.resize(*size.call)
      when 2 then terminal.history_limit = random.rand(0..10)
      else terminal.feed(TOKENS.sample(random:))
      end
      assert_true consistent?(terminal.screen), "seed #{seed}"
    end
  end

  def consistent?(screen)
    screen.history.size <= screen.history_limit && (!screen.pending_wrap || screen.x == screen.cols - 1) &&
      screen.lines.size == screen.rows && screen.visible_lines.size == screen.rows &&
      screen.x.between?(0, screen.cols - 1) && screen.y.between?(0, screen.rows - 1) &&
      screen.lines.all? { |line| consistent_line?(line, screen.cols) }
  end

  def consistent_line?(line, cols)
    orphan = (0...cols).any? { |x| line.spacer?(x) && (x.zero? || [0, 32].include?(line.chars[x - 1])) }
    long = line.chars.any? { |char| char.is_a?(String) && char.length > Obentou::Line::CODEPOINT_LIMIT }
    line.chars.size == cols && line.styles.size == cols && line.styles.none?(&:nil?) && !orphan && !long
  end
end
