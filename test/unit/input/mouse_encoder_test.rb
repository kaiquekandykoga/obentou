# frozen_string_literal: true

require "test_helper"

class MouseEncoderTest < Test::Unit::TestCase
  def encode(action, button, x, y, tracking:, sgr: true, modifiers: 0, **)
    Obentou::Input::MouseEncoder.encode(action, button, x, y, tracking:, sgr:, modifiers:, **)
  end

  test "encodes buttons in both formats" do
    assert_equal "\e[<0;3;5M", encode(:down, :left, 2, 4, tracking: :mouse_click)
    assert_equal "\e[<2;3;5m", encode(:up, :right, 2, 4, tracking: :mouse_click)
    assert_equal "\e[M #%".b, encode(:down, :left, 2, 4, tracking: :mouse_click, sgr: false)
    assert_equal "\e[M##%".b, encode(:up, :left, 2, 4, tracking: :mouse_click, sgr: false)
  end

  test "encodes the wheel and modifiers" do
    assert_equal "\e[<64;1;1M", encode(:down, :wheel_up, 0, 0, tracking: :mouse_click)
    assert_equal "\e[<81;1;1M", encode(:down, :wheel_down, 0, 0, tracking: :mouse_click,
                                                                 modifiers: Obentou::Input::KeyPress::CTRL)
  end

  test "encodes the wheel that goes sideways" do
    assert_equal "\e[<66;1;1M", encode(:down, :wheel_left, 0, 0, tracking: :mouse_click)
    assert_equal "\e[<83;1;1M", encode(:down, :wheel_right, 0, 0, tracking: :mouse_click,
                                                                  modifiers: Obentou::Input::KeyPress::CTRL)
    %i[wheel_left wheel_right].each { |button| assert_nil encode(:down, button, 0, 0, tracking: :mouse_press) }
  end

  test "sends only the events that the program asked for" do
    assert_nil encode(:move, :left, 0, 0, tracking: :mouse_click)
    assert_equal "\e[<32;1;1M", encode(:move, :left, 0, 0, tracking: :mouse_drag)
    assert_nil encode(:move, nil, 0, 0, tracking: :mouse_drag)
    assert_equal "\e[<35;1;1M", encode(:move, nil, 0, 0, tracking: :mouse_motion)
    assert_nil encode(:up, :left, 0, 0, tracking: :mouse_press)
    assert_nil encode(:down, :left, 0, 0, tracking: nil)
  end

  test "reports only plain presses of the buttons in X10 mode" do
    modifiers = Obentou::Input::KeyPress::ALT | Obentou::Input::KeyPress::CTRL
    assert_equal "\e[M\"!!".b, encode(:down, :right, 0, 0, tracking: :mouse_press, sgr: false, modifiers:)
    assert_nil encode(:down, :wheel_up, 0, 0, tracking: :mouse_press)
    assert_nil encode(:down, :wheel_down, 0, 0, tracking: :mouse_press)
  end

  test "cannot send far positions in the old format" do
    assert_nil encode(:down, :left, 300, 0, tracking: :mouse_click, sgr: false)
  end

  test "sends positions in pixels, always in the new format" do
    options = { tracking: :mouse_motion, sgr: false, pixels: true }
    assert_equal "\e[<0;1;1M", encode(:down, :left, 0, 0, **options)
    assert_equal "\e[<0;1235;457m", encode(:up, :left, 1234.75, 456.2, **options)
    assert_equal "\e[<35;300;2M", encode(:move, nil, 299, 1, **options)
    assert_nil encode(:move, nil, 299, 1, **options, tracking: :mouse_click)
  end
end
