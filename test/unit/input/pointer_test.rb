# frozen_string_literal: true

require "test_helper"
require_relative "controller_fakes"

class PointerTest < Test::Unit::TestCase
  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 4)
    @terminal.set_cell_size(10, 20)
    @app = ControllerFakes::FakeApp.new(@terminal, Obentou::Config.new)
    @input = Obentou::Input::Controller.new(@app)
  end

  test "programs can have the position in pixels, for every movement" do
    @terminal.feed("\e[?1003h\e[?1016h")
    @input.mouse_down(:left, 15.5, 25, 1, 0)
    @input.mouse_move(16, 25, 0)
    @input.mouse_move(16.4, 25, 0)
    @input.mouse_move(17, 25, 0)
    @input.mouse_up(:left, 17, 25, 0)
    @input.wheel(1, 0)
    assert_equal "\e[<0;16;26M\e[<32;17;26M\e[<32;18;26M\e[<0;18;26m\e[<64;18;26M", @app.sent
  end

  test "positions in pixels stay on the screen" do
    @terminal.feed("\e[?1003h\e[?1016h")
    @input.mouse_down(:left, -5, 1000, 1, 0)
    @input.mouse_up(:left, 1000, -5, 0)
    assert_equal "\e[<0;1;80M\e[<0;200;1m", @app.sent
  end

  test "a movement inside a cell still selects nothing in pixel mode" do
    @terminal.feed("hello\e[?1003h\e[?1016h")
    @input.mouse_down(:left, 5, 5, 1, Obentou::Input::KeyPress::SHIFT)
    @input.mouse_move(7, 7, 0)
    assert_true @input.selection.empty?
  end
end
