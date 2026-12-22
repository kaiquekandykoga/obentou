# frozen_string_literal: true

require "test_helper"

class SdlOpenGLTest < Test::Unit::TestCase
  Files = Struct.new(:installed)

  # A copy of Sdl whose C functions are fakes: only +working+ can be loaded.
  def sdl(working:)
    @tried = tried = []
    Obentou::Native::Sdl.dup.tap do |sdl|
      sdl.define_singleton_method(:gl_load_library) do |path|
        tried << path
        working.include?(path) ? 0 : -1
      end
      sdl.define_singleton_method(:get_error) { "Failed loading #{tried.last || "libGL.so"}" }
    end
  end

  test "leaves the choice of the OpenGL library to SDL" do
    sdl(working: [nil, "/x/libGL.so.3"]).load_opengl(Files.new(["/x/libGL.so.3"]))
    assert_equal [nil], @tried
  end

  test "tries the installed files in order when SDL finds no OpenGL library" do
    files = Files.new(%w[/x/libGL.so.4 /x/libGL.so.3 /x/libGL.so.2])
    sdl(working: ["/x/libGL.so.3"]).load_opengl(files)
    assert_equal [nil, "/x/libGL.so.4", "/x/libGL.so.3"], @tried
  end

  data("no files" => [[], "libGL.so"], "a broken file" => [["/x/libGL.so.3"], "/x/libGL.so.3"])
  test "raises the message of SDL when no OpenGL library works" do |(installed, culprit)|
    error = assert_raise(Obentou::Error) { sdl(working: []).load_opengl(Files.new(installed)) }
    assert_equal "SDL: Failed loading #{culprit}", error.message
    assert_equal [nil, *installed], @tried
  end
end
