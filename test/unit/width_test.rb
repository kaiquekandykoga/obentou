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

  data(
    "letter" => ["a\uFE0F", 1],
    "letter with a mark" => ["e\u0301\uFE0F", 1],
    "keycap" => ["1\uFE0F\u20E3", 2],
    "symbol" => ["©\uFE0F", 2],
    "symbol after a prepended character" => ["\u0600❤\uFE0F", 2],
    "ideograph" => ["弁\uFE0F", 2]
  )
  test "emoji presentation makes only emoji wide" do |(cluster, expected)|
    assert_equal expected, Obentou::Width.of(cluster)
  end

  data("first vowel" => "\u{D7B0}", "last vowel" => "\u{D7C6}", "first final" => "\u{D7CB}", "last final" => "\u{D7FB}")
  test "the extended Hangul letters join the syllable before" do |letter|
    assert_equal 0, Obentou::Width.of(letter)
    assert_equal 2, Obentou::Width.of("\u1100#{letter}")
    assert_false Obentou::Width.simple?(letter)
  end

  data(
    "Thai" => ["ก\u0E33", 2],
    "Thai with a tone mark" => ["น\u0E49\u0E33", 2],
    "Lao" => ["ກ\u0EB3", 2],
    "Lao with a tone mark" => ["ກ\u0EC9\u0EB3", 2],
    "repeated" => ["ก\u0E33\u0E33", 2],
    "alone" => ["\u0E33", 1],
    "alone after a prepended character" => ["\u0600\u0E33", 1]
  )
  test "the vowel am takes one more cell" do |(cluster, expected)|
    assert_equal expected, Obentou::Width.of(cluster)
  end
end
