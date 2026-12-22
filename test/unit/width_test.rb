# frozen_string_literal: true

require "test_helper"

class WidthTest < Test::Unit::TestCase
  data(
    "ascii" => ["a", 1],
    "latin" => ["é", 1],
    "box drawing" => ["─", 1],
    "hiragana" => ["あ", 2],
    "hangul" => ["한", 2],
    "emoji" => ["🍱", 2],
    "text symbol" => ["❤", 1],
    "symbol with emoji presentation" => ["❤️", 2],
    "zwj family" => ["👨‍👩‍👧", 2],
    "flag" => ["🇯🇵", 2],
    "combining mark" => ["\u0301", 0],
    "base with combining mark" => ["e\u0301", 1],
    "zero width joiner" => ["\u200D", 0]
  )
  test "measures a grapheme cluster in cells" do |(cluster, expected)|
    assert_equal expected, Obentou::Width.of(cluster)
  end

  test "simple text needs neither segmentation nor width lookups" do
    assert_true Obentou::Width.simple?("plain ─ текст")
    assert_false Obentou::Width.simple?("弁当")
    assert_false Obentou::Width.simple?("e\u0301")
  end

  data(
    "digit after an Arabic number sign" => ["\u0600\u0661", 1],
    "wide character after a prepended character" => ["\u0600弁", 2],
    "only zero width characters" => ["\u0600\u0601", 0],
    "only a joiner and a variation selector" => ["\u200D\uFE0F", 0]
  )
  test "measures the first character of a cluster that has a width" do |(cluster, expected)|
    assert_equal expected, Obentou::Width.of(cluster)
  end
end
