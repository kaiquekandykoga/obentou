# frozen_string_literal: true

require "test_helper"

class GeometryTest < Test::Unit::TestCase
  SCREEN = [0, 25, 1000, 700].freeze
  # To the left of the first one, and smaller.
  SECOND = [-800, 0, 800, 600].freeze

  def geometry(x, y, width, height, fullscreen: false)
    Obentou::Window::Geometry.new(x:, y:, width:, height:, fullscreen:)
  end

  def assert_fits(expected, given, areas = [SCREEN, SECOND])
    assert_equal geometry(*expected), geometry(*given).fit(areas)
  end

  test "a window that is wholly inside stays as it is" do
    assert_fits [100, 125, 400, 300], [100, 125, 400, 300]
    assert_fits [-800, 0, 800, 600], [-800, 0, 800, 600]
    assert geometry(100, 125, 400, 300, fullscreen: true).fit([SCREEN]).fullscreen
  end

  data("left and top" => [[-50, 0], [0, 25]], "right and bottom" => [[900, 700], [600, 425]])
  test "a window over an edge moves inside" do |(position, expected)|
    assert_fits [*expected, 400, 300], [*position, 400, 300], [SCREEN]
  end

  test "a window between two displays goes to the one with its larger part" do
    assert_fits [0, 100, 400, 300], [-100, 100, 400, 300]
    assert_fits [-400, 100, 400, 300], [-300, 100, 400, 300]
  end

  test "a window that is larger than the display shrinks to it" do
    assert_fits [0, 25, 1000, 700], [10, 30, 3000, 2000], [SCREEN]
    assert_fits [10, 25, 500, 700], [10, 30, 500, 2000], [SCREEN]
  end

  test "a window on a display that is gone goes to the middle of the first one" do
    assert_fits [300, 225, 400, 300], [5000, 5000, 400, 300]
    assert_fits [0, 25, 1000, 700], [5000, 5000, 4000, 3000]
    assert_fits [300, 225, 400, 300], [1000, 100, 400, 300]
  end

  test "a window is never too small to use" do
    assert_fits [10, 30, 100, 50], [10, 30, 1, -5]
    assert_fits [5, 5, 100, 50], [5, 5, 400, 300], [[5, 5, 20, -10]]
  end

  test "without any known display, a window keeps its size and has no position" do
    assert_fits [nil, nil, 400, 300], [5000, 5000, 400, 300], []
  end

  data("with a display" => [SCREEN], "without" => [])
  test "values of any size become ones that C can hold" do |areas|
    huge = 10**30
    [huge, -huge].product([huge, -huge]).each do |position, size|
      fitted = geometry(position, position, size, size).fit(areas)
      [fitted.x, fitted.y, fitted.width, fitted.height].compact.each do |value|
        assert_equal value, [value].pack("l").unpack1("l")
      end
    end
  end
end
