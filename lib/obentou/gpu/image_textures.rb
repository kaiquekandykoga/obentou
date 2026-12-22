# frozen_string_literal: true

module Obentou
  module Gpu
    # Keeps a texture for every image on the screen, and moves animations on.
    class ImageTextures
      Gl = Native::Gl

      Entry = Struct.new(:name, :frame, :started_at)

      # Milliseconds until an animation needs another picture, or nil.
      attr_reader :next_frame_in

      def initialize
        @entries = {}.compare_by_identity
      end

      # Prepares the images that are about to be drawn and frees the others.
      def prepare(images, time)
        images = images.uniq(&:object_id)
        release_all_but(images)
        @next_frame_in = nil
        images.each { |image| update(image, @entries[image] ||= create(image, time), time) }
      end

      def [](image) = @entries.fetch(image).name

      private

      def create(image, time)
        name = Gl.generate(:textures)
        Gl.bind_texture(Gl::TEXTURE_2D, name)
        Gl.tex_parameteri(Gl::TEXTURE_2D, Gl::TEXTURE_MIN_FILTER, Gl::LINEAR)
        Gl.tex_parameteri(Gl::TEXTURE_2D, Gl::TEXTURE_MAG_FILTER, Gl::LINEAR)
        Gl.tex_parameteri(Gl::TEXTURE_2D, Gl::TEXTURE_WRAP_S, Gl::CLAMP_TO_EDGE)
        Gl.tex_parameteri(Gl::TEXTURE_2D, Gl::TEXTURE_WRAP_T, Gl::CLAMP_TO_EDGE)
        internal, format = formats(image)
        Gl.tex_image2d(Gl::TEXTURE_2D, 0, internal, image.width, image.height, 0, format, Gl::UNSIGNED_BYTE,
                       image.pixels)
        Entry.new(name:, frame: 0, started_at: time)
      end

      def update(image, entry, time)
        return unless image.animated?

        elapsed = time - entry.started_at
        @next_frame_in = [@next_frame_in, image.time_to_next_frame(elapsed)].compact.min
        frame = image.frame_index(elapsed)
        return if frame == entry.frame

        entry.frame = frame
        Gl.bind_texture(Gl::TEXTURE_2D, entry.name)
        Gl.tex_sub_image2d(Gl::TEXTURE_2D, 0, 0, 0, image.width, image.height, formats(image).last,
                           Gl::UNSIGNED_BYTE, image.frames[frame].pixels)
      end

      def formats(image) = image.channels == 4 ? [Gl::RGBA8, Gl::RGBA] : [Gl::RGB8, Gl::RGB]

      def release_all_but(images)
        return if @entries.empty?

        unused = @entries.reject { |image, _| images.any? { |visible| visible.equal?(image) } }
        unused.each do |image, entry|
          Gl.delete_textures(1, [entry.name].pack("I"))
          @entries.delete(image)
        end
      end
    end
  end
end
