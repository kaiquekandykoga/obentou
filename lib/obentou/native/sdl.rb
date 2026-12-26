# frozen_string_literal: true

require "fiddle/import"
require_relative "c_functions"

module Obentou
  module Native
    # The parts of SDL2 that a window, its input and its GL context need.
    module Sdl
      include CFunctions

      LIBRARY = Library.new("SDL2", linux: "libSDL2-2.0.so.0", package: "sdl2")
      OPENGL = Library.new("GL", linux: "libGL.so.1")

      INIT_VIDEO = 0x20
      WINDOW_OPENGL = 0x2
      WINDOW_HIDDEN = 0x8
      WINDOW_RESIZABLE = 0x20
      WINDOW_ALLOW_HIGHDPI = 0x2000
      WINDOW_FULLSCREEN_DESKTOP = 0x1001
      WINDOW_POSITION_UNDEFINED = 0x1FFF0000

      # SDL_GLattr
      GL_ALPHA_SIZE = 3
      GL_DOUBLEBUFFER = 5
      GL_DEPTH_SIZE = 6
      GL_CONTEXT_MAJOR_VERSION = 17
      GL_CONTEXT_MINOR_VERSION = 18
      GL_CONTEXT_FLAGS = 20
      GL_CONTEXT_PROFILE_MASK = 21
      GL_CONTEXT_FORWARD_COMPATIBLE = 2
      GL_CONTEXT_PROFILE_CORE = 1

      FUNCTIONS = {
        SDL_Init: [[UINT], INT], SDL_Quit: [[], VOID], SDL_GetVersion: [[POINTER], VOID], SDL_GetError: [[], POINTER],
        SDL_SetHint: [[POINTER, POINTER], INT],
        SDL_CreateWindow: [[POINTER, INT, INT, INT, INT, UINT], POINTER], SDL_DestroyWindow: [[POINTER], VOID],
        SDL_SetWindowTitle: [[POINTER, POINTER], VOID], SDL_SetWindowFullscreen: [[POINTER, UINT], INT],
        SDL_GetWindowFlags: [[POINTER], UINT], SDL_GetWindowSize: [[POINTER, POINTER, POINTER], VOID],
        SDL_SetWindowSize: [[POINTER, INT, INT], VOID],
        SDL_GetWindowPosition: [[POINTER, POINTER, POINTER], VOID], SDL_SetWindowPosition: [[POINTER, INT, INT], VOID],
        SDL_GetWindowBordersSize: [[POINTER, POINTER, POINTER, POINTER, POINTER], INT],
        SDL_GetNumVideoDisplays: [[], INT], SDL_GetDisplayUsableBounds: [[INT, POINTER], INT],
        SDL_GL_SetAttribute: [[INT, INT], INT], SDL_GL_CreateContext: [[POINTER], POINTER],
        SDL_GL_DeleteContext: [[POINTER], VOID], SDL_GL_SetSwapInterval: [[INT], INT],
        SDL_GL_LoadLibrary: [[POINTER], INT], SDL_GL_UnloadLibrary: [[], VOID],
        SDL_GL_GetProcAddress: [[POINTER], POINTER],
        SDL_GL_GetDrawableSize: [[POINTER, POINTER, POINTER], VOID],
        SDL_StartTextInput: [[], VOID], SDL_SetTextInputRect: [[POINTER], VOID],
        SDL_GetClipboardText: [[], POINTER], SDL_SetClipboardText: [[POINTER], INT], SDL_free: [[POINTER], VOID],
        SDL_PollEvent: [[POINTER], INT], SDL_PushEvent: [[POINTER], INT], SDL_GetModState: [[], INT],
        SDL_HasEvent: [[UINT], INT], SDL_EventState: [[UINT, INT], UCHAR],
        SDL_AddEventWatch: [[POINTER, POINTER], VOID], SDL_DelEventWatch: [[POINTER, POINTER], VOID],
        SDL_CreateSystemCursor: [[INT], POINTER], SDL_SetCursor: [[POINTER], VOID],
        SDL_WaitEventTimeout: [[POINTER, INT], INT], SDL_GL_SwapWindow: [[POINTER], VOID]
      }.freeze

      module Records
        extend Fiddle::Importer

        LongTextEditingEvent = struct ["unsigned int type", "unsigned int timestamp", "unsigned int window",
                                       "char *text", "int start", "int length"]
      end

      class << self
        # Such as [2, 0, 14], or nil before the library is loaded.
        attr_reader :version

        def load
          return self if @handle

          @handle = LIBRARY.open
          # Any SDL function can send an event, and SDL holds a lock while it
          # calls our event watch, which needs Ruby's global lock. So no call
          # may hold the global lock while it waits for SDL's.
          FUNCTIONS.each { |name, signature| attach(ruby_name(name), @handle[name.to_s], *signature, blocking: true) }
          @version = "\0\0\0".b.tap { |numbers| get_version(numbers) }.bytes
          self
        end

        def error = get_error.to_s.force_encoding(Encoding::UTF_8)

        # Raises when a function reports failure with a negative number or NULL.
        def check(result)
          failed = result.is_a?(Integer) ? result.negative? : result.null?
          raise Error, "SDL: #{error}" if failed

          result
        end

        # SDL opens OpenGL by name, which fails on NetBSD: its libGL is in a
        # directory that Ruby does not search. Needs gl_unload_library later.
        def load_opengl(library = OPENGL)
          result = gl_load_library(nil)
          return if result.zero? || library.installed.any? { |file| gl_load_library(file).zero? }

          check(result)
        end

        private

        # SDL_GL_SwapWindow => gl_swap_window
        def ruby_name(name)
          name.to_s.delete_prefix("SDL_").gsub(/([a-z])([A-Z])/, '\1_\2').downcase.to_sym
        end
      end
    end
  end
end
