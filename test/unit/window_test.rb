# frozen_string_literal: true

require "test_helper"

class WindowEventTest < Test::Unit::TestCase
  # Translates events without a display.
  class Translator < Obentou::Window
    def initialize = nil # rubocop:disable Lint/MissingSuper
    public :translate
  end

  NORMAL = 0
  FLIPPED = 1

  # An SDL_MouseWheelEvent.
  def wheel(steps, precise, direction)
    event = [Obentou::Window::MOUSE_WHEEL, 0, 1, 0, 0, steps, direction, 0.0, precise].pack("L4l2Lf2")
    Translator.new.translate(event.ljust(Obentou::Window::EVENT_SIZE, "\0"))
  end

  data("precise" => [1, 0.5, 0.5], "whole steps" => [-2, 0.0, -2.0])
  test "reports the wheel in the direction that the user chose" do |(steps, precise, expected)|
    assert_equal [:wheel, expected], wheel(steps, precise, NORMAL)
    assert_equal [:wheel, expected], wheel(steps, precise, FLIPPED)
  end
end
