# frozen_string_literal: true

require "test_helper"

# A read from the program can end anywhere, also inside a grapheme cluster.
class TerminalChunksTest < Test::Unit::TestCase
  include TerminalHelpers

  CHARACTERS = ["a", "1", " ", "弁", "👩", "👩", "💻", "❤", "❤", "\u200D", "\u200D", "\uFE0F", "\uFE0F", "🇧", "🇷",
                "\u{1F3FD}", "\u0301", "\u0600", "\u0661", "\u200B", "\u1112", "\u1161", "\u{D7B0}", "\u{D7CB}",
                "ก", "\u0E49", "\u0E33", "\u0EB3",
                "\u261D", "\uFF76", "\uFF9E", "\u0915", "\u094D", "\u0937"].freeze
  MODES = ["", "\e[?7l", "\e[4h", "\e[?7l\e[4h"].freeze

  def grid(terminal)
    screen = terminal.screen
    rows = (screen.history + screen.lines).map { |line| [line.chars, line.styles, line.wrapped, line.gap?] }
    [rows, screen.x, screen.y, screen.pending_wrap]
  end

  def assert_same_grid(chunks, before: "", after: "", **size)
    whole, split = Array.new(2) { build_terminal(**size).tap { |terminal| terminal.feed(before) } }
    whole.feed(chunks.join)
    chunks.each { |chunk| split.feed(chunk) }
    [whole, split].each { |terminal| terminal.feed(after) }
    assert_equal grid(whole), grid(split), "#{before.dump} #{chunks.map(&:dump)} #{size}"
  end

  data(
    "joiner" => ["👩", "\u200D💻"],
    "joiner at the end" => ["👩\u200D", "💻"],
    "narrow character after a joiner" => ["👩\u200D", "❤"],
    "flag" => ["🇧", "🇷"],
    "skin tone" => ["👩", "\u{1F3FD}"],
    "emoji presentation" => ["❤", "\uFE0F"],
    "emoji presentation after ASCII text" => %W[ab1 \uFE0F\u20E3x],
    "prepended character" => ["a\u0600", "\u0661b"]
  )
  test "joins a cluster that was cut" do |chunks|
    assert_same_grid(chunks)
    terminal = build_terminal
    chunks.each { |chunk| terminal.feed(chunk) }
    drawn = terminal.screen.lines[0].chars - [Obentou::Line::BLANK, Obentou::Line::SPACER]
    assert_equal chunks.join.grapheme_clusters.size, drawn.size
  end

  data("consonant" => ["ก\u0E33"], "tone mark" => ["น\u0E49\u0E33"], "in pieces" => %W[น \u0E49 \u0E33])
  test "a Thai cluster with the vowel am takes the cells that programs count" do |chunks|
    assert_same_grid(chunks)
    terminal = build_terminal
    chunks.each { |chunk| terminal.feed(chunk) }
    assert_equal [2, 0], cursor(terminal)
  end

  test "a character that becomes wide at the right edge moves to the next row" do
    assert_same_grid(%W[abcd❤ \uFE0F x], cols: 5)
    assert_same_grid(%W[❤ \u0301 \uFE0F x], cols: 5, before: "\e[41m\e[2Kabc弁\e[1;5H")
    assert_same_grid(%W[a❤ \uFE0F x], cols: 5, before: "abcd弁\e[1;1Habcde\e[4h\e[1;4H")
    assert_same_grid(%W[abcd❤ \uFE0F x], cols: 5, before: "\e[?7l")
  end

  test "does not join text across a sequence or a cursor movement" do
    ["\e[m", "\e[1;3H", "\r\n", "\e7", "\e]0;x\a", "\e_Gq=2;\e\\", "\eP$q\e\\"].each do |between|
      terminal = build_terminal
      terminal.feed("🇧#{between}🇷")
      assert_equal "🇧🇷".codepoints, terminal.screen.lines.flat_map(&:chars) - [Obentou::Line::BLANK]
    end
  end

  test "does not join text across a resize" do
    terminal = build_terminal
    terminal.feed("🇧")
    terminal.resize(12, 4)
    terminal.feed("🇷")
    assert_equal "🇧🇷".codepoints, terminal.screen.lines[0].chars.first(2)
  end

  test "repeats a cluster that was cut" do
    assert_same_grid(["👩", "\u200D💻"], after: "\e[2b")
  end

  test "limits a cluster that arrives in many chunks" do
    limit = Obentou::Line::CODEPOINT_LIMIT
    assert_same_grid(["👩", *["\u0301"] * (limit * 2), "\u200D", "💻", "x"])
    assert_same_grid(["\u0600"] * (limit * 2))
  end

  test "text that arrives one codepoint at a time gives the same cells" do
    400.times do |seed|
      random = Random.new(seed)
      before = Array.new(random.rand(20)) { ["a", "b", "弁", "\e[41m"].sample(random:) }.join
      chunks = Array.new(random.rand(2..25)) { CHARACTERS.sample(random:) }
      before += "\e[1;#{random.rand(1..6)}H#{MODES.sample(random:)}"
      assert_same_grid(chunks, before:, cols: random.rand(2..9), rows: 3)
    end
  end

  data("alone" => [%W[\uFF76 \uFF9E |], 3], "after a wide character" => [%W[漢 \uFF76 \uFF9E |], 5],
       "semi-voiced" => [%W[漢 \uFF8A \uFF9F |], 5], "conjunct" => [%W[\u0915 \u094D \u0937 |], 3])
  test "a cluster of several letters takes the cells that programs count" do |(pieces, expected)|
    assert_same_grid(pieces)
    [pieces, [pieces.join]].each do |chunks|
      terminal = build_terminal
      chunks.each { |chunk| terminal.feed(chunk) }
      assert_equal [expected, 0], cursor(terminal)
    end
  end

  data(
    "a space" => ["a 🏽b", ["a", " ", "🏽", nil, "b"]],
    "a letter" => ["a🏽b", ["a", "🏽", nil, "b"]],
    "an emoji that has none" => ["🍱🏽b", ["🍱", nil, "🏽", nil, "b"]],
    "another skin tone" => ["👩🏽🏻b", ["👩🏽", nil, "🏻", nil, "b"]],
    "nothing" => ["🏽b", ["🏽", nil, "b"]],
    "a character that can have one" => ["👩🏽b", ["👩🏽", nil, "b"]],
    "one with emoji presentation" => ["\u261D\uFE0F🏽b", ["\u261D\uFE0F🏽", nil, "b"]],
    "one in a sequence" => ["👨🏽\u200D💻b", ["👨🏽\u200D💻", nil, "b"]],
    "a joiner that follows it" => ["❤🏽\u200D💻b", ["❤", "🏽\u200D", nil, "💻", nil, "b"]]
  )
  test "a skin tone has the cells that programs count after" do |(text, expected)|
    cells = expected.map { |char| char.nil? ? Obentou::Line::SPACER : char }
    (0..text.length).map { |cut| [text[0, cut], text[cut..]] }.push(text.chars, text.b.chars).each do |chunks|
      terminal = build_terminal
      chunks.each { |chunk| terminal.feed(chunk) }
      chars = terminal.screen.lines[0].chars.first(cells.size)
      assert_equal(cells, chars.map { |char| char.is_a?(Integer) && char.positive? ? char.chr("UTF-8") : char })
      assert_equal [cells.size, 0], cursor(terminal)
    end
  end

  test "text with skin tones gives the same cells in any pieces" do
    characters = [" ", "弁", "👩", "❤", "\u261D", "\u200D", "\uFE0F", "\u0301", "\u0600", "🏽", "🏻", "🇧"]
    300.times do |seed|
      random = Random.new(seed)
      chunks = Array.new(random.rand(2..12)) { characters.sample(random:) }
      assert_same_grid(chunks, before: MODES.sample(random:), cols: random.rand(2..9), rows: 3)
    end
  end
end
