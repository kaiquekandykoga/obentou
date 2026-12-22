# frozen_string_literal: true

require "test_helper"

class SdlImageTest < Test::Unit::TestCase
  SdlImage = Obentou::Native::SdlImage
  LOADED = Fiddle::Pointer.new(1)

  # A copy of SdlImage whose C functions are fakes that return a surface of
  # this size, and note what is freed.
  def library(width, height)
    pixels = Fiddle::Pointer.malloc(16, Fiddle::RUBY_FREE)
    pixels[0, 16] = "0123456789abcdef"
    @surface = surface = SdlImage::Records::SurfaceRecord.malloc(Fiddle::RUBY_FREE)
    surface.width = width
    surface.height = height
    surface.pitch = width * 4
    surface.pixels = pixels
    @freed = freed = []
    SdlImage.dup.tap do |library|
      library.define_singleton_method(:memory_stream) { |*| nil }
      library.define_singleton_method(:load_stream) { |*| LOADED }
      library.define_singleton_method(:convert) { |*| surface.to_ptr }
      library.define_singleton_method(:free_surface) { |pointer| freed << pointer.to_i }
    end
  end

  test "frees both surfaces of a picture" do
    image = library(2, 2).decode("data")
    assert_equal [2, 2, "0123456789abcdef"], [image.width, image.height, image.pixels]
    assert_equal [LOADED.to_i, @surface.to_i], @freed
  end

  test "frees both surfaces of a picture that is too large" do
    assert_raise(Obentou::Graphics::DecodeError) { library(1_000_000, 1_000_000).decode("data") }
    assert_equal [LOADED.to_i, @surface.to_i], @freed
  end
end
