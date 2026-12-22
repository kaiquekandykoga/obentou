# frozen_string_literal: true

require "test_helper"

class SgrTest < Test::Unit::TestCase
  Style = Obentou::Style

  def apply(params, style = Style::DEFAULT)
    Obentou::Sgr.apply(style, params)
  end

  test "sets and clears attributes" do
    style = apply("1;3;9;53")
    assert_true style.bold?
    assert_true style.italic?
    assert_true style.strike?
    assert_true style.overline?
    assert_false apply("22", style).bold?
    assert_same Style::DEFAULT, apply("0", style)
    assert_same Style::DEFAULT, apply("", style)
  end

  test "sets palette colors" do
    assert_equal 1, apply("31").fg
    assert_equal 9, apply("91").fg
    assert_equal 4, apply("44").bg
    assert_equal 12, apply("104").bg
    assert_equal 200, apply("38;5;200").fg
    assert_nil apply("39", apply("31")).fg
  end

  data("semicolons" => "38;2;1;2;3", "colons" => "38:2:1:2:3", "colons with color space" => "38:2::1:2:3")
  test "sets direct colors" do |params|
    assert_equal Obentou::Color.direct(1, 2, 3), apply(params).fg
  end

  data("semicolons" => "38;2;300;0;0", "colons" => "38:2:0:256:0", "color space" => "38:2::0:0:999")
  test "ignores a direct color that is too high, with" do |params|
    assert_equal Style::DEFAULT, apply(params)
    assert_equal Style::DEFAULT.with(flags: Style::BOLD), apply("#{params};1")
  end

  test "keeps reading after an extended color" do
    style = apply("38;5;10;48;2;1;2;3;1")
    assert_equal 10, style.fg
    assert_equal Obentou::Color.direct(1, 2, 3), style.bg
    assert_true style.bold?
  end

  data("single" => ["4", 1], "double" => ["21", 2], "curly" => ["4:3", 3], "dotted" => ["4:4", 4],
       "dashed" => ["4:5", 5], "none" => ["4:0", 0])
  test "sets underline shapes" do |(params, expected)|
    assert_equal expected, apply(params).underline
  end

  test "colors the underline" do
    style = apply("4;58:5:9")
    assert_equal 9, style.underline_color
    assert_nil apply("59", style).underline_color
  end

  test "ignores truncated and unknown parameters" do
    assert_equal Style::DEFAULT, apply("38;5")
    assert_equal Style::DEFAULT, apply("38")
    assert_equal Style::DEFAULT, apply("999")
  end
end
