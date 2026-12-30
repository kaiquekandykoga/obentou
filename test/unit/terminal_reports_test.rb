# frozen_string_literal: true

require "test_helper"

# What programs can ask, and the answers.
class TerminalReportsTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  data("ESC Z" => "\eZ", "C1 control" => "\u009A", "CSI c" => "\e[c")
  test "tells its attributes after" do |request|
    @terminal.feed(request)
    assert_equal "\e[?62;4;21;22;28;52c", @replies
  end

  data("primary" => "c", "secondary" => ">c")
  test "answers only the question for all attributes, the" do |request|
    @terminal.feed("\e[#{request.sub("c", "1c")}")
    assert_empty @replies
    @terminal.feed("\e[#{request.sub("c", "0c")}")
    assert_match(/c\z/, @replies)
  end

  REGISTERS = Obentou::Graphics::Sixel::COLOR_REGISTERS

  data(
    "read colors" => ["1;1", "1;0;#{REGISTERS}"],
    "reset colors" => ["1;2", "1;0;#{REGISTERS}"],
    "set colors" => ["1;3;16", "1;3;0"],
    "most colors" => ["1;4", "1;0;#{REGISTERS}"],
    "read size" => ["2;1", "2;0;80;64"],
    "reset size" => ["2;2", "2;3;0"],
    "set size" => ["2;3;100;100", "2;3;0"],
    "largest size" => ["2;4", "2;0;80;64"],
    "unknown action" => ["1;5", "1;2;0"],
    "no action" => ["2", "2;2;0"],
    "unknown item" => ["3;1", "3;1;0"],
    "unknown item and action" => ["9;9", "9;1;0"]
  )
  test "answers for the graphics attributes" do |(request, expected)|
    @terminal.set_cell_size(8, 16)
    @terminal.feed("\e[?#{request}S")
    assert_equal "\e[?#{expected}S", @replies
  end

  data("printer" => %w[15 13], "locked keys" => %w[25 20], "keyboard" => ["26", "27;1"])
  test "answers like a VT220 about its" do |(request, expected)|
    @terminal.feed("\e[?#{request}n")
    assert_equal "\e[?#{expected}n", @replies
  end

  test "tells its version only when it is asked for it" do
    @terminal.feed("\e[>1q")
    assert_empty @replies
    @terminal.feed("\e[>q\e[>0q")
    assert_equal "\eP>|obentou #{Obentou::VERSION}\e\\" * 2, @replies
  end

  test "the row of a cursor above the scroll region is not negative" do
    @terminal.feed("\e[?6h\e[1;3H\e7\e[3;4r\e8\e[6n\e[?6n")
    assert_equal "\e[1;3R\e[?1;3R", @replies
  end

  test "always answers whether the theme is dark, whatever colors a program chose" do
    @terminal.feed("\e]11;#000000\a\e[?996n")
    assert_equal "\e[?997;2n", @replies
  end
end
