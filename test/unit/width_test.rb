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

  data("line separator" => "\u2028", "paragraph separator" => "\u2029")
  test "takes no cell for a" do |separator|
    assert_equal 0, Obentou::Width.of(separator)
    assert_false Obentou::Width.simple?("a#{separator}")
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

  data(
    "pointing hand" => ["\u{261D}\u{1F3FD}", 2],
    "detective" => ["\u{1F575}\u{1F3FD}", 2],
    "person with a ball" => ["\u{26F9}\u{1F3FD}", 2],
    "victory hand" => ["\u{270C}\u{1F3FD}", 2],
    "detective in a sequence" => ["\u{1F575}\u{1F3FD}\u200D\u2642", 2],
    "hand without a skin tone" => ["\u{261D}", 1]
  )
  test "a skin tone gives emoji presentation" do |(cluster, expected)|
    assert_equal expected, Obentou::Width.of(cluster)
  end

  data(
    "conjunct" => ["क्ष", 2],
    "conjunct of three" => ["क्ष्म", 2],
    "conjunct with a vowel sign" => ["क्षा", 2],
    "consonant with a spacing vowel sign" => ["का", 1],
    "Tamil" => ["கி", 1],
    "voiced kana" => ["\uFF76\uFF9E", 2],
    "semi-voiced kana" => ["\uFF8A\uFF9F", 2],
    "voicing mark alone" => ["\uFF9E", 1],
    "wide kana with a narrow voicing mark" => ["カ\uFF9E", 2]
  )
  test "every letter of a cluster takes its cells, up to two" do |(cluster, expected)|
    assert_equal expected, Obentou::Width.of(cluster)
  end

  data(
    "alone" => ["🇧", 1],
    "with a mark" => ["🇧\u0301", 1],
    "with a joiner" => ["🇧\u200D", 1],
    "with a variation selector" => ["🇧\uFE0F", 1],
    "after a prepended character" => ["\u0600🇧", 1],
    "with another one" => ["🇧🇷", 2],
    "with another one and a mark" => ["🇧🇷\u0301", 2],
    "with another one after a prepended character" => ["\u0600🇧🇷", 2]
  )
  test "a letter of a flag takes one cell, and a pair of them two:" do |(cluster, expected)|
    assert_equal expected, Obentou::Width.of(cluster)
  end

  data("Devanagari" => "\u093E", "Myanmar" => "\u102C", "Myanmar visarga" => "\u1038", "Tai Tham" => "\u1A61")
  test "a spacing mark takes no cell of its own" do |mark|
    assert_equal 0, Obentou::Width.of(mark)
  end

  data("alone" => "\u302E", "after a syllable" => "\uAC00\u302E")
  test "a Hangul tone mark is as wide as a syllable" do |cluster|
    assert_equal 2, Obentou::Width.of(cluster)
  end

  data(
    "alone" => ["🏽", 2],
    "a space" => [" 🏽", 3],
    "a letter" => ["a🏽", 3],
    "a wide character" => ["弁🏽", 4],
    "an emoji that has none" => ["🍱🏽", 4],
    "another skin tone" => ["👩🏽🏻", 4],
    "a mark" => ["👩\u0301🏽", 4],
    "a prepended character" => ["\u0600🏽", 2],
    "a character that can have one" => ["👩🏽", 2],
    "one with emoji presentation" => ["\u261D\uFE0F🏽", 2],
    "one in a sequence" => ["👨🏽\u200D💻", 2],
    "two in a sequence" => ["👩🏽\u200D🤝\u200D👨🏿", 2]
  )
  test "a skin tone belongs only to a character that can have one, here after" do |(text, expected)|
    assert_equal expected, Obentou::Width.of(text)
    assert_equal(expected, Obentou::Width.each_cluster(text).sum { |cluster| Obentou::Width.of(cluster) })
  end

  data(
    "no skin tone" => ["ae\u0301弁", %W[a e\u0301 弁]],
    "a skin tone of its own" => ["a 🏽b", ["a", " ", "🏽", "b"]],
    "a joiner after one of its own" => ["❤🏽\u200D💻", ["❤", "🏽\u200D", "💻"]],
    "several" => ["👩🏽🏻🏿", ["👩🏽", "🏻", "🏿"]],
    "nothing" => ["", []]
  )
  test "splits text into the clusters that have cells of their own with" do |(text, expected)|
    assert_equal expected, Obentou::Width.each_cluster(text).to_a
  end
end
