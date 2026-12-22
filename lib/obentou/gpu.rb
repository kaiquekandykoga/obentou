# frozen_string_literal: true

module Obentou
  # Draws the terminal with OpenGL.
  module Gpu
    autoload :Renderer, "#{__dir__}/gpu/renderer"
  end
end

require_relative "gpu/row_builder"
require_relative "gpu/view"
