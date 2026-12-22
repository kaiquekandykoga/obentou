# frozen_string_literal: true

module Obentou
  # Turns keys and mouse movements into what programs and people expect.
  module Input
  end
end

require_relative "input/key_press"
require_relative "input/key_encoder"
require_relative "input/mouse_encoder"
require_relative "input/selection"
require_relative "input/link_finder"
require_relative "input/controller"
