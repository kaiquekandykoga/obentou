# frozen_string_literal: true

module Obentou
  module Gpu
    # Keeps a texture for every image on the screen, and moves animations on.
    class ImageTextures
      Gl = Native::Gl

      Entry = Struct.new(:name, :frame)

      # Milliseconds until an animation needs another picture, or nil.
      attr_reader :next_frame_in

      def initialize(size_limit: Gl.max_texture_size)
        @size_limit = size_limit
        @entries = {}.compare_by_identity
        # Outlives the textures, so that an animation goes on while it is out of
        # view, but does not keep the images.
        @started_at = ObjectSpace::WeakKeyMap.new
      end

      # Prepares the images that are about to be drawn and frees the others.
      def prepare(images, time)
        images = images.uniq(&:object_id)
        release_all_but(images)
        @next_frame_in = nil
        images.each { |image| update(image, @entries[image] ||= create(image), time) }
      end

      def [](image) = @entries.fetch(image).name

      # How many pixels of the image, in a row and in a column, one of its texture stands for.
      def step(image) = [image.width, image.height].map { |size| size.ceildiv(@size_limit) }

      def texture_size(image) = [image.width, image.height].zip(step(image)).map { |size, step| size.ceildiv(step) }

      private

      def create(image)
        name = Gl.generate(:textures)
        Gl.bind_texture(Gl::TEXTURE_2D, name)
        # The shader filters. The default would need smaller copies of the image.
        Gl.tex_parameteri(Gl::TEXTURE_2D, Gl::TEXTURE_MIN_FILTER, Gl::NEAREST)
        internal, format = formats(image)
        Gl.tex_image2d(Gl::TEXTURE_2D, 0, internal, *texture_size(image), 0, format, Gl::UNSIGNED_BYTE,
                       reduce(image, image.pixels))
        Entry.new(name:, frame: 0)
      end

      # Leaves out pixels of an image that is larger than a texture can be.
      def reduce(image, pixels)
        step = step(image)
        return pixels if step == [1, 1]

        stride = image.width * image.channels
        width, height = texture_size(image)
        cell = "a#{image.channels}"
        rest = "x#{(step[0] - 1) * image.channels}"
        Array.new(height) do |y|
          row = pixels.byteslice(y * step[1] * stride, stride)
          step[0] == 1 ? row : row.unpack(((cell + rest) * (width - 1)) + cell).join
        end.join
      end

      def update(image, entry, time)
        return unless image.animated?

        elapsed = time - (@started_at[image] ||= time)
        @next_frame_in = [@next_frame_in, image.time_to_next_frame(elapsed)].compact.min
        frame = image.frame_index(elapsed)
        return if frame == entry.frame

        entry.frame = frame
        Gl.bind_texture(Gl::TEXTURE_2D, entry.name)
        Gl.tex_sub_image2d(Gl::TEXTURE_2D, 0, 0, 0, *texture_size(image), formats(image).last,
                           Gl::UNSIGNED_BYTE, reduce(image, image.frames[frame].pixels))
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
