# frozen_string_literal: true

module Obentou
  module Gpu
    # A linked pair of GLSL programs and its uniforms.
    class Shader
      Gl = Native::Gl

      # Draws the rectangles that RowBuilder packs. A corner comes from the
      # vertex number, so there is no vertex data, only data per rectangle.
      QUAD_VERTEX = <<~GLSL
        #version 330 core
        layout(location = 0) in vec4 rectangle;
        layout(location = 1) in vec4 source;
        layout(location = 2) in vec4 color;
        layout(location = 3) in float mode;
        layout(location = 4) in float row;
        uniform vec2 viewport;
        uniform vec2 origin;
        uniform float atlas_size;
        out vec2 position_on_atlas;
        flat out vec4 tint;
        flat out int kind;

        void main() {
          vec2 corner = vec2(gl_VertexID & 1, gl_VertexID >> 1);
          vec2 position = origin + rectangle.xy + corner * rectangle.zw + vec2(0.0, row);
          gl_Position = vec4(position / viewport * vec2(2.0, -2.0) + vec2(-1.0, 1.0), 0.0, 1.0);
          position_on_atlas = (source.xy + corner * source.zw) / atlas_size;
          tint = color;
          kind = int(mode);
        }
      GLSL

      QUAD_FRAGMENT = <<~GLSL
        #version 330 core
        in vec2 position_on_atlas;
        flat in vec4 tint;
        flat in int kind;
        uniform sampler2D masks;
        uniform sampler2D colors;
        uniform float blink;
        out vec4 result;

        void main() {
          int shape = kind & 3;
          if (shape == 0) result = vec4(tint.rgb * tint.a, tint.a);
          else if (shape == 1) result = vec4(tint.rgb, 1.0) * tint.a * texture(masks, position_on_atlas).r;
          else result = texture(colors, position_on_atlas) * tint.a;
          if ((kind & 4) != 0) result *= blink;
        }
      GLSL

      # Sizes on the image are in pixels. The corners stay inside of +grid+ (left,
      # top, right, bottom), and show the pixel that belongs there. A scissor would
      # do the same, but with one, the software renderer of macOS can lose the image.
      IMAGE_VERTEX = <<~GLSL
        #version 330 core
        uniform vec2 viewport;
        uniform vec4 rectangle;
        uniform vec4 source;
        uniform vec4 grid;
        out vec2 position_on_image;
        flat out vec2 distance_of_pixels;

        void main() {
          distance_of_pixels = source.zw / rectangle.zw;
          vec2 corner = vec2(gl_VertexID & 1, gl_VertexID >> 1);
          vec2 position = clamp(rectangle.xy + corner * rectangle.zw, grid.xy, grid.zw);
          gl_Position = vec4(position / viewport * vec2(2.0, -2.0) + vec2(-1.0, 1.0), 0.0, 1.0);
          position_on_image = source.xy + (position - rectangle.xy) / rectangle.zw * source.zw;
        }
      GLSL

      # Blends the four closest pixels, as GL_LINEAR does, but only those between
      # the first and the last one of +limits+ (left, top, right, bottom), and
      # weighted by their alpha: transparent ones have no color. When the image is
      # shrunk, a pixel of the window covers more of them, and shows their average.
      IMAGE_FRAGMENT = <<~GLSL
        #version 330 core
        in vec2 position_on_image;
        flat in vec2 distance_of_pixels;
        uniform vec4 limits;
        uniform sampler2D image;
        out vec4 result;

        vec4 pixel(ivec2 position) {
          vec4 color = texelFetch(image, clamp(position, ivec2(limits.xy), ivec2(limits.zw)), 0);
          return vec4(color.rgb * color.a, color.a);
        }

        vec4 blend(vec2 position) {
          ivec2 corner = ivec2(floor(position));
          vec2 part = fract(position);
          vec4 upper = mix(pixel(corner), pixel(corner + ivec2(1, 0)), part.x);
          vec4 lower = mix(pixel(corner + ivec2(0, 1)), pixel(corner + ivec2(1, 1)), part.x);
          return mix(upper, lower, part.y);
        }

        void main() {
          vec2 samples = clamp(ceil(distance_of_pixels - 0.001), 1.0, 8.0);
          vec4 sum = vec4(0.0);
          for (float y = 0.5; y < samples.y; y++)
            for (float x = 0.5; x < samples.x; x++)
              sum += blend(position_on_image - 0.5 + (vec2(x, y) / samples - 0.5) * distance_of_pixels);
          result = sum / (samples.x * samples.y);
        }
      GLSL

      def initialize(vertex, fragment)
        @program = Gl.create_program
        [[Gl::VERTEX_SHADER, vertex], [Gl::FRAGMENT_SHADER, fragment]].each do |type, source|
          Gl.attach_shader(@program, compile(type, source))
        end
        Gl.link_program(@program)
        if Gl.integer(:get_programiv, @program, Gl::LINK_STATUS).zero?
          fail_with(Gl.log(:get_program_info_log, @program))
        end
        @locations = {}
      end

      def use = Gl.use_program(@program)

      # Integers select texture units; floats are values.
      def set(name, *values)
        location = @locations[name] ||= Gl.get_uniform_location(@program, name.to_s)
        case values.size
        when 1 then values[0].is_a?(Integer) ? Gl.uniform1i(location, *values) : Gl.uniform1f(location, *values)
        when 2 then Gl.uniform2f(location, *values)
        when 4 then Gl.uniform4f(location, *values)
        end
      end

      private

      def compile(type, source)
        shader = Gl.create_shader(type)
        text = Fiddle::Pointer[source]
        Gl.shader_source(shader, 1, [text.to_i].pack("J"), nil)
        Gl.compile_shader(shader)
        fail_with(Gl.log(:get_shader_info_log, shader)) if Gl.integer(:get_shaderiv, shader, Gl::COMPILE_STATUS).zero?
        shader
      end

      def fail_with(log) = raise(Error, "cannot build a shader: #{log}")
    end
  end
end
