# frozen_string_literal: true

module Obentou
  # Draws the terminal with OpenGL.
  module Gpu
    autoload :Overlay, "#{__dir__}/gpu/overlay"
    autoload :Renderer, "#{__dir__}/gpu/renderer"
  end
end

require_relative "gpu/image_parts"
require_relative "gpu/row_builder"
require_relative "gpu/view"
