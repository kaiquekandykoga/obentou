# frozen_string_literal: true

require "test_helper"

class PlainTextTest < Test::Unit::TestCase
  PlainText = Obentou::Input::PlainText

  data(
    "UTF-8" => ["café 弁当", "café 弁当"], "bytes" => ["café".b, "café"], "wrong bytes" => ["a\xFFb", "a\uFFFDb"],
    "Latin" => ["café".encode("ISO-8859-1"), "café"], "two bytes" => ["café".encode("UTF-16LE"), "café"],
    "no encoding that Ruby converts" => [(+"abc").force_encoding("UTF-7"), "abc"],
    "a symbol" => [:copy, "copy"], "nothing" => [nil, ""],
    "control characters" => ["a\e[1m\r\n\tb\u009B\u0000c", "a [1m b c"], "spaces around" => [" a\n", "a"]
  )
  test "makes one clean line of" do |(value, text)|
    line = PlainText.line(value)
    assert_equal text, line
    assert_equal [Encoding::UTF_8, true], [line.encoding, line.valid_encoding?]
  end

  test "cuts what is too long" do
    assert_equal "ab", PlainText.line("ab" * 1000, limit: 2)
    assert_equal PlainText::LIMIT, PlainText.line("x" * 10_000).length
  end

  test "leaves the text that it gets alone" do
    text = "a\n".b.freeze
    PlainText.line(text)
    assert_equal "a\n".b, text
  end
end
