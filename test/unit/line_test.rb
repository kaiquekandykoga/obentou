# frozen_string_literal: true

require "test_helper"

class LineTest < Test::Unit::TestCase
  Style = Obentou::Style

  setup { @line = Obentou::Line.new(6) }

  test "writes text" do
    @line.write(1, "abc".codepoints, Style::DEFAULT)
    assert_equal " abc  ", @line.text
    assert_equal 4, @line.length
  end

  test "a wide character uses two cells" do
    @line.put(0, "弁".ord, 2, Style::DEFAULT)
    assert_equal "弁    ", @line.text
    assert_true @line.spacer?(1)
  end

  test "overwriting half of a wide character blanks the other half" do
    @line.put(0, "弁".ord, 2, Style::DEFAULT)
    @line.write(1, [97], Style::DEFAULT)
    assert_equal " a    ", @line.text

    @line.put(2, "弁".ord, 2, Style::DEFAULT)
    @line.write(2, [98], Style::DEFAULT)
    assert_equal " ab   ", @line.text
  end

  test "inserts and deletes cells" do
    @line.write(0, "abcdef".codepoints, Style::DEFAULT)
    @line.insert(1, 2, Style::DEFAULT)
    assert_equal "a  bcd", @line.text
    @line.delete(1, 2, Style::DEFAULT)
    assert_equal "abcd  ", @line.text
  end

  test "attaches combining marks to a cell" do
    @line.write(0, "e".codepoints, Style::DEFAULT)
    @line.combine(0, "\u0301")
    assert_equal "e\u0301     ", @line.text
  end

  test "every change drops the cached geometry" do
    changes = [-> { @line.write(0, [97], Style::DEFAULT) }, -> { @line.erase(0, 2, Style::DEFAULT) },
               -> { @line.erase_unprotected(0, 6, Style::DEFAULT) },
               -> { @line.insert(0, 1, Style::DEFAULT) }, -> { @line.resize(8) }]
    changes.each do |change|
      @line.cache = :geometry
      change.call
      assert_nil @line.cache
    end
  end

  test "erases what is not protected" do
    @line.write(0, "abcdef".codepoints, Style::DEFAULT)
    @line.write(2, "CD".codepoints, Style::PROTECTED_DEFAULT)
    found = [[0, 2], [0, 3], [2, 2], [4, 2]].map { |x, count| @line.protected_in?(x, count) }
    assert_equal [false, true, true, false], found
    @line.erase_unprotected(1, 5, Style::DEFAULT)
    assert_equal "a CD  ", @line.text
  end

  test "every change is erased, also after the line was erased selectively" do
    guard = Style::PROTECTED_DEFAULT
    changes = {
      "write" => ->(line) { line.write(0, "xyz".codepoints, Style::DEFAULT) },
      "write protected" => ->(line) { line.write(4, [97], guard) }, "put" => ->(line) { line.put(2, 0x5F01, 2, guard) },
      "restore" => ->(line) { line.restore(0, 97, Style::DEFAULT) },
      "restore protected" => ->(line) { line.restore(0, 97, guard) },
      "combine" => ->(line) { line.combine(0, "\u0301") },
      "erase" => ->(line) { line.erase(1, 2, Style::DEFAULT) }, "erase all" => ->(line) { line.erase(0, 6, guard) },
      "insert" => ->(line) { line.insert(1, 1, Style::DEFAULT) },
      "delete" => ->(line) { line.delete(1, 1, Style::DEFAULT) },
      "resize" => ->(line) { line.resize(9) }, "resize to fewer" => ->(line) { line.resize(3) },
      "replace" => ->(line) { line.replace([97, 98], [guard, Style::DEFAULT]) }, "nothing" => ->(line) {}
    }
    changes.each do |name, change|
      [true, false].each do |guarded|
        line = Obentou::Line.new(6)
        line.write(2, "CD".codepoints, guard) if guarded
        line.erase_unprotected(0, 6, Style::DEFAULT)
        [line.dup, line].each do |changed|
          change.call(changed)
          expected = changed.chars.zip(changed.styles).map { |char, style| style.protected? ? char : Obentou::Line::BLANK }
          changed.erase_unprotected(0, changed.size, Style::DEFAULT)
          assert_equal expected, changed.chars, name
        end
      end
    end
  end

  test "slices text for a selection" do
    @line.write(0, "abcdef".codepoints, Style::DEFAULT)
    assert_equal "cde", @line.text(2, 3)
  end

  test "limits the codepoints of a cell" do
    limit = Obentou::Line::CODEPOINT_LIMIT
    @line.write(0, "ab".codepoints, Style::DEFAULT)
    (limit + 5).times { @line.combine(0, "\u0301") }
    @line.combine(1, "\u0301" * 1000)
    assert_equal [limit, limit], @line.chars.first(2).map(&:length)
  end
end
