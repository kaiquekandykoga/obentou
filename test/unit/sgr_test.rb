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

  test "no parameter changes or shows the marks of prompts and protected text" do
    marks = Style::PROMPT | Style::PROTECTED
    style = Style::DEFAULT.with(flags: marks | Style::BOLD, fg: 1)
    assert_equal Style::DEFAULT.with(flags: marks), apply("0", style)
    assert_equal "0;1;31", Obentou::Sgr.describe(style)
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

  data("bold" => "1:2", "bold and zero" => "1:0", "color" => "31:1", "reset" => "0:1", "end of underline" => "24:1")
  test "ignores parts that belong to no attribute of" do |params|
    style = Style::DEFAULT.with(fg: 2, underline: 1)
    assert_equal style, apply(params, style)
    assert_equal style.with(flags: Style::ITALIC), apply("#{params};3", style)
  end

  data("palette color" => ["38;5:1", 1], "direct color" => ["38;2:1:2:3", Obentou::Color.direct(1, 2, 3)])
  test "the parts of an extended color can follow a semicolon in a" do |(params, expected)|
    assert_equal Style::DEFAULT.with(fg: expected, flags: Style::INVERSE), apply("#{params};7")
  end

  data(["", "1;3", "2;5;7;8;9;53", "4:3;58;5;1", "31;42", "97;100", "38;5;16;48;5;231", "38;2;1;2;3;48;2;0;0;0;4"]
         .to_h { |params| [params, params] })
  test "describes a style with parameters that make it again" do |params|
    style = Obentou::Sgr.apply(Obentou::Style::DEFAULT, params)
    assert_equal style, Obentou::Sgr.apply(Obentou::Style::DEFAULT, Obentou::Sgr.describe(style))
  end
end
