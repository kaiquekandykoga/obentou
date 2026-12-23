# frozen_string_literal: true

require_relative "c_functions"

module Obentou
  module Native
    # The OpenGL 3.3 core functions that the renderer uses.
    module Gl
      include CFunctions

      COLOR_BUFFER_BIT = 0x4000
      TRIANGLE_STRIP = 0x5
      ONE = 1
      ONE_MINUS_SRC_ALPHA = 0x303
      BLEND = 0xBE2
      UNPACK_ALIGNMENT = 0xCF5
      PACK_ALIGNMENT = 0xD05
      MAX_TEXTURE_SIZE = 0xD33
      TEXTURE_2D = 0xDE1
      UNSIGNED_BYTE = 0x1401
      SHORT = 0x1402
      UNSIGNED_SHORT = 0x1403
      UNSIGNED_INT = 0x1405
      FLOAT_TYPE = 0x1406
      RED = 0x1903
      RGB = 0x1907
      RGBA = 0x1908
      RENDERER = 0x1F01
      VERSION_STRING = 0x1F02
      NEAREST = 0x2600
      TEXTURE_MAG_FILTER = 0x2800
      TEXTURE_MIN_FILTER = 0x2801
      RGB8 = 0x8051
      RGBA8 = 0x8058
      R8 = 0x8229
      TEXTURE0 = 0x84C0
      ARRAY_BUFFER = 0x8892
      STREAM_DRAW = 0x88E0
      FRAGMENT_SHADER = 0x8B30
      VERTEX_SHADER = 0x8B31
      COMPILE_STATUS = 0x8B81
      LINK_STATUS = 0x8B82
      FRAMEBUFFER = 0x8D40
      COLOR_ATTACHMENT0 = 0x8CE0

      FUNCTIONS = {
        glActiveTexture: [[UINT]], glAttachShader: [[UINT, UINT]], glBindBuffer: [[UINT, UINT]],
        glBindFramebuffer: [[UINT, UINT]], glBindTexture: [[UINT, UINT]], glBindVertexArray: [[UINT]],
        glBlendFunc: [[UINT, UINT]], glBufferData: [[UINT, LONG, POINTER, UINT]], glClear: [[UINT]],
        glClearColor: [[FLOAT, FLOAT, FLOAT, FLOAT]], glCompileShader: [[UINT]], glCreateProgram: [[], UINT],
        glCreateShader: [[UINT], UINT], glDeleteFramebuffers: [[INT, POINTER]],
        glDeleteTextures: [[INT, POINTER]], glDrawArrays: [[UINT, INT, INT]],
        glDrawArraysInstanced: [[UINT, INT, INT, INT]], glEnable: [[UINT]], glEnableVertexAttribArray: [[UINT]],
        glFinish: [[]], glFramebufferTexture2D: [[UINT, UINT, UINT, UINT, INT]], glGenBuffers: [[INT, POINTER]],
        glGenFramebuffers: [[INT, POINTER]], glGenTextures: [[INT, POINTER]], glGenVertexArrays: [[INT, POINTER]],
        glGetError: [[], UINT], glGetIntegerv: [[UINT, POINTER]], glGetProgramInfoLog: [[UINT, INT, POINTER, POINTER]],
        glGetProgramiv: [[UINT, UINT, POINTER]], glGetShaderInfoLog: [[UINT, INT, POINTER, POINTER]],
        glGetShaderiv: [[UINT, UINT, POINTER]], glGetString: [[UINT], POINTER],
        glGetUniformLocation: [[UINT, POINTER], INT], glLinkProgram: [[UINT]], glPixelStorei: [[UINT, INT]],
        glReadPixels: [[INT, INT, INT, INT, UINT, UINT, POINTER]],
        glShaderSource: [[UINT, INT, POINTER, POINTER]],
        glTexImage2D: [[UINT, INT, INT, INT, INT, INT, UINT, UINT, POINTER]],
        glTexParameteri: [[UINT, UINT, INT]],
        glTexSubImage2D: [[UINT, INT, INT, INT, INT, INT, UINT, UINT, POINTER]],
        glUniform1f: [[INT, FLOAT]], glUniform1i: [[INT, INT]], glUniform2f: [[INT, FLOAT, FLOAT]],
        glUniform4f: [[INT, FLOAT, FLOAT, FLOAT, FLOAT]], glUseProgram: [[UINT]],
        glVertexAttribDivisor: [[UINT, UINT]], glVertexAttribPointer: [[UINT, INT, UINT, UCHAR, INT, POINTER]],
        glViewport: [[INT, INT, INT, INT]]
      }.freeze

      class << self
        # Addresses are only valid for the current GL context.
        def load
          FUNCTIONS.each do |name, (arguments, result)|
            address = Sdl.gl_get_proc_address(name.to_s)
            raise Error, "OpenGL 3.3 is required, but #{name} is missing" if address.null?

            attach(name.to_s.delete_prefix("gl").gsub(/([a-z])([A-Z])/, '\1_\2').downcase, address, arguments,
                   result || VOID)
          end
          self
        end

        # Calls a glGen* function for one object and returns its name.
        def generate(kind)
          name = "\0".b * Fiddle::SIZEOF_INT
          public_send(:"gen_#{kind}", 1, name)
          name.unpack1("I")
        end

        def integer(function, object, parameter)
          value = "\0".b * Fiddle::SIZEOF_INT
          public_send(function, object, parameter, value)
          value.unpack1("i")
        end

        # How wide and high a texture can be.
        def max_texture_size
          value = "\0".b * Fiddle::SIZEOF_INT
          get_integerv(MAX_TEXTURE_SIZE, value)
          value.unpack1("i")
        end

        def log(function, object)
          text = "\0".b * 4096
          public_send(function, object, text.bytesize, nil, text)
          text.unpack1("Z*")
        end
      end
    end
  end
end
