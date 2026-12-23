# frozen_string_literal: true

require "test_helper"

class SdlImageTest < Test::Unit::TestCase
  SdlImage = Obentou::Native::SdlImage

  setup do
    @freed = []
    @converted = []
  end

  def surface(width, height, pixels: nil)
    SdlImage::Records::SurfaceRecord.malloc(Fiddle::RUBY_FREE).tap do |surface|
      surface.width = width
      surface.height = height
      surface.pitch = width * 4
      surface.pixels = pixels
    end
  end

  # A copy of SdlImage whose C functions are fakes that return these surfaces,
  # and note what is converted and freed.
  def library(loaded, result = nil)
    converted = @converted
    freed = @freed
    SdlImage.dup.tap do |library|
      library.define_singleton_method(:memory_stream) { |*| nil }
      library.define_singleton_method(:load_stream) { |*| loaded.to_ptr }
      library.define_singleton_method(:convert) { |pointer, *| (converted << pointer.to_i) && result.to_ptr }
      library.define_singleton_method(:free_surface) { |pointer| freed << pointer.to_i }
    end
  end

  test "frees both surfaces of a picture" do
    loaded = surface(2, 2)
    result = surface(2, 2, pixels: Fiddle::Pointer["0123456789abcdef"])
    image = library(loaded, result).decode("data")
    assert_equal [2, 2, "0123456789abcdef"], [image.width, image.height, image.pixels]
    assert_equal [loaded.to_i, result.to_i], @freed
  end

  test "frees both surfaces of a picture whose pixels cannot be read" do
    loaded = surface(2, 2)
    result = surface(2, 2, pixels: Fiddle::NULL)
    assert_raise(Fiddle::DLError) { library(loaded, result).decode("data") }
    assert_equal [loaded.to_i, result.to_i], @freed
  end

  # A converted copy would need gigabytes.
  test "frees a picture that is too large without converting it" do
    loaded = surface(1_000_000, 1_000_000)
    assert_raise(Obentou::Graphics::DecodeError) { library(loaded, surface(1_000_000, 1_000_000)).decode("data") }
    assert_empty @converted
    assert_equal [loaded.to_i], @freed
  end
end
