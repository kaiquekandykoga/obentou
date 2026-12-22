# frozen_string_literal: true

module Obentou
  # Finds fonts and turns text into glyphs on a texture atlas.
  module Font
    class NotFound < Error; end

    # A font file, and which of its faces to use.
    Source = Data.define(:path, :index)

    # A bitmap on the atlas (+u+, +v+) and its place relative to a cell. Color
    # glyphs live on their own atlas.
    Glyph = Data.define(:x, :y, :width, :height, :u, :v, :color)

    REGULAR = 0
    BOLD = 1
    ITALIC = 2
  end
end

require_relative "font/bitmap"
require_relative "font/atlas"
require_relative "font/box_drawing"
require_relative "font/decorations"
require_relative "font/face"
require_relative "font/locator"
require_relative "font/collection"
