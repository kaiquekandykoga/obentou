# frozen_string_literal: true

require_relative "shader"
require_relative "image_textures"

module Obentou
  module Gpu
    # Draws a terminal with a few instanced calls per frame. The current thread
    # must own a GL context.
    class Renderer
      Gl = Native::Gl

      ATTRIBUTES = [
        # location, components, type, normalized, offset
        [0, 4, Gl::SHORT, 0, 0], [1, 4, Gl::UNSIGNED_SHORT, 0, 8], [2, 4, Gl::UNSIGNED_BYTE, 1, 16],
        [3, 1, Gl::UNSIGNED_INT, 0, 20]
      ].freeze
      ROW_ATTRIBUTE = 4
      # The Kitty protocol draws images with a lower z under the backgrounds of cells.
      LOWEST_Z_ABOVE_BACKGROUNDS = -(2**30)
      # In pixels of an image. A part that ends this close to a pixel does not touch it.
      ROUNDING_ERROR = 1e-3

      attr_reader :fonts

      def initialize
        Gl.load
        @quads = Shader.new(Shader::QUAD_VERTEX, Shader::QUAD_FRAGMENT)
        @pictures = Shader.new(Shader::IMAGE_VERTEX, Shader::IMAGE_FRAGMENT)
        @images = ImageTextures.new
        @quad_buffer = Gl.generate(:buffers)
        @row_buffer = Gl.generate(:buffers)
        @quad_array = create_quad_array
        @empty_array = Gl.generate(:vertex_arrays)
        @masks = create_atlas_texture(Gl::R8, Gl::RED)
        @colors = create_atlas_texture(Gl::RGBA8, Gl::RGBA)
        Gl.pixel_storei(Gl::UNPACK_ALIGNMENT, 1)
        Gl.pixel_storei(Gl::PACK_ALIGNMENT, 1)
        Gl.enable(Gl::BLEND)
        Gl.blend_func(Gl::ONE, Gl::ONE_MINUS_SRC_ALPHA)
      end

      def fonts=(fonts)
        return if fonts.equal?(@fonts)

        @fonts = fonts
        @builder = nil
      end

      # Milliseconds until an animation needs another frame, or nil.
      def next_frame_in = @images.next_frame_in

      # True when the last frame had text that blinks.
      def blinking? = @blinking

      def draw(terminal, view)
        prepare(terminal)
        rows, cursor = build_frame(terminal, view)
        @blinking = rows.any?(&:blinking)
        upload_atlases
        placements = terminal.screen.visible_placements
        @images.prepare(placements.map(&:image), view.time)
        lowest, below, above = layers(placements)

        clear(terminal.palette.background, view)
        draw_placements(lowest, terminal.screen, view)
        draw_rows(rows, :backgrounds, view)
        draw_placements(below, terminal.screen, view)
        draw_selection(view)
        draw_rows(rows, :glyphs, view)
        draw_placements(above, terminal.screen, view)
        draw_overlay(cursor, terminal.screen.y + terminal.screen.scroll_offset, view)
      end

      # Draws to an image instead of the window.
      def capture(terminal, view)
        target = create_target(view.width, view.height)
        draw(terminal, view)
        pixels = "\0".b * (view.width * view.height * 4)
        Gl.read_pixels(0, 0, view.width, view.height, Gl::RGBA, Gl::UNSIGNED_BYTE, pixels)
        Graphics::Image.new(width: view.width, height: view.height, channels: 4, pixels: flip(pixels, view))
      ensure
        release_target(target) if target
      end

      private

      # -- Setup -----------------------------------------------------------

      def create_quad_array
        array = Gl.generate(:vertex_arrays)
        Gl.bind_vertex_array(array)
        Gl.bind_buffer(Gl::ARRAY_BUFFER, @quad_buffer)
        ATTRIBUTES.each do |location, components, type, normalized, offset|
          Gl.vertex_attrib_pointer(location, components, type, normalized, RowBuilder::QUAD_SIZE, offset)
        end
        Gl.bind_buffer(Gl::ARRAY_BUFFER, @row_buffer)
        Gl.vertex_attrib_pointer(ROW_ATTRIBUTE, 1, Gl::FLOAT_TYPE, 0, 4, 0)
        (0..ROW_ATTRIBUTE).each do |location|
          Gl.enable_vertex_attrib_array(location)
          Gl.vertex_attrib_divisor(location, 1)
        end
        array
      end

      def create_atlas_texture(internal, format)
        size = Font::Collection::ATLAS_SIZE
        texture = Gl.generate(:textures)
        Gl.bind_texture(Gl::TEXTURE_2D, texture)
        Gl.tex_parameteri(Gl::TEXTURE_2D, Gl::TEXTURE_MIN_FILTER, Gl::NEAREST)
        Gl.tex_parameteri(Gl::TEXTURE_2D, Gl::TEXTURE_MAG_FILTER, Gl::NEAREST)
        Gl.tex_image2d(Gl::TEXTURE_2D, 0, internal, size, size, 0, format, Gl::UNSIGNED_BYTE, nil)
        texture
      end

      def create_target(width, height)
        texture = Gl.generate(:textures)
        Gl.bind_texture(Gl::TEXTURE_2D, texture)
        Gl.tex_parameteri(Gl::TEXTURE_2D, Gl::TEXTURE_MIN_FILTER, Gl::NEAREST)
        Gl.tex_image2d(Gl::TEXTURE_2D, 0, Gl::RGBA8, width, height, 0, Gl::RGBA, Gl::UNSIGNED_BYTE, nil)
        framebuffer = Gl.generate(:framebuffers)
        Gl.bind_framebuffer(Gl::FRAMEBUFFER, framebuffer)
        Gl.framebuffer_texture2d(Gl::FRAMEBUFFER, Gl::COLOR_ATTACHMENT0, Gl::TEXTURE_2D, texture, 0)
        [framebuffer, texture]
      end

      def release_target((framebuffer, texture))
        Gl.bind_framebuffer(Gl::FRAMEBUFFER, 0)
        Gl.delete_framebuffers(1, [framebuffer].pack("I"))
        Gl.delete_textures(1, [texture].pack("I"))
      end

      # OpenGL starts at the bottom row.
      def flip(pixels, view)
        stride = view.width * 4
        Array.new(view.height) { |y| pixels.byteslice((view.height - 1 - y) * stride, stride) }.join
      end

      # -- Rows ------------------------------------------------------------

      def prepare(terminal)
        return if @builder && @palette.equal?(terminal.palette)

        @palette = terminal.palette
        @builder = RowBuilder.new(@fonts, @palette)
      end

      # Returns the rows and the rectangles of the cursor. When the atlas is
      # full, it starts over with only the glyphs of this frame. If even those
      # do not fit, some are left out, until the frame changes.
      def build_frame(terminal, view)
        frame = [build_rows(terminal), build_cursor(terminal, view)]
        return frame if !@fonts.full? || @crowded == contents(frame, view)

        @fonts.start_over
        frame = [build_rows(terminal), build_cursor(terminal, view)]
        @crowded = @fonts.full? ? contents(frame, view) : nil
        frame
      end

      # Identifies what needs glyphs. The cursor is not part of it, so that its
      # blinking does not build a crowded screen again.
      def contents((rows, _), view) = [rows.map(&:object_id), view.preedit]

      def build_rows(terminal)
        version = [@fonts.object_id, @fonts.generation, @palette.object_id, @palette.version]
        terminal.screen.visible_lines.map do |line|
          cached = line.cache
          next cached if cached && cached.version == version

          line.cache = @builder.build(line, version:)
        end
      end

      def upload_atlases
        [[@masks, @fonts.mask_atlas, Gl::RED], [@colors, @fonts.color_atlas, Gl::RGBA]].each do |texture, atlas, format|
          uploads = atlas.take_uploads
          next if uploads.empty?

          Gl.bind_texture(Gl::TEXTURE_2D, texture)
          uploads.each do |x, y, width, height, pixels|
            Gl.tex_sub_image2d(Gl::TEXTURE_2D, 0, x, y, width, height, format, Gl::UNSIGNED_BYTE, pixels)
          end
        end
      end

      # -- Drawing ---------------------------------------------------------

      def clear(color, view)
        channels = [16, 8, 0].map { |shift| ((color >> shift) & 0xFF) / 255.0 }
        Gl.viewport(0, 0, view.width, view.height)
        Gl.clear_color(*channels, 1.0)
        Gl.clear(Gl::COLOR_BUFFER_BIT)
      end

      def draw_rows(rows, layer, view)
        data = rows.map(&layer)
        offsets = data.each_with_index.map do |quads, index|
          [(index * @fonts.cell_height).to_f].pack("f") * (quads.bytesize / RowBuilder::QUAD_SIZE)
        end
        draw_quads(data.join, offsets.join, view)
      end

      def draw_quads(data, offsets, view)
        return if data.empty?

        @quads.use
        @quads.set(:viewport, view.width.to_f, view.height.to_f)
        @quads.set(:origin, view.padding.to_f, view.padding.to_f)
        @quads.set(:atlas_size, Font::Collection::ATLAS_SIZE.to_f)
        @quads.set(:blink, view.blink ? 1.0 : 0.0)
        bind_atlases
        Gl.bind_vertex_array(@quad_array)
        upload(@quad_buffer, data)
        upload(@row_buffer, offsets)
        Gl.draw_arrays_instanced(Gl::TRIANGLE_STRIP, 0, 4, data.bytesize / RowBuilder::QUAD_SIZE)
      end

      def bind_atlases
        [[:colors, @colors, 1], [:masks, @masks, 0]].each do |name, texture, unit|
          Gl.active_texture(Gl::TEXTURE0 + unit)
          Gl.bind_texture(Gl::TEXTURE_2D, texture)
          @quads.set(name, unit)
        end
      end

      def upload(buffer, data)
        Gl.bind_buffer(Gl::ARRAY_BUFFER, buffer)
        Gl.buffer_data(Gl::ARRAY_BUFFER, data.bytesize, data, Gl::STREAM_DRAW)
      end

      # Draws rectangles that all belong to one row.
      def draw_overlay(quads, row, view)
        count = quads.bytesize / RowBuilder::QUAD_SIZE
        draw_quads(quads, [(row * @fonts.cell_height).to_f].pack("f") * count, view)
      end

      def in_drawing_order(placements)
        placements.group_by(&:z).sort_by(&:first).flat_map { |_, same| order_by_id(same) }
      end

      # With the same z, the later one is on top. But in the Kitty protocol, the
      # image with the higher id is, and other images have no id: they stay
      # where they are. sort_by alone would mix the placements of one image.
      def order_by_id(placements)
        known = placements.select { |placement| placement.image.id }
        known = known.each_with_index.sort_by { |placement, index| [placement.image.id, index] }.map(&:first)
        placements.map { |placement| placement.image.id ? known.shift : placement }
      end

      # The images under the backgrounds, under the text and over the text.
      def layers(placements)
        below, above = in_drawing_order(placements).partition { |placement| placement.z.negative? }
        [*below.partition { |placement| placement.z < LOWEST_Z_ABOVE_BACKGROUNDS }, above]
      end

      def draw_placements(placements, screen, view)
        return if placements.empty?

        @pictures.use
        @pictures.set(:viewport, view.width.to_f, view.height.to_f)
        @pictures.set(:image, 0)
        Gl.active_texture(Gl::TEXTURE0)
        Gl.bind_vertex_array(@empty_array)
        @pictures.set(:grid, *grid(screen, view))
        placements.each { |placement| draw_placement(placement, screen, view) }
      end

      # Images can be larger than the grid, or partly scrolled out of it.
      def grid(screen, view)
        edge = view.padding.to_f
        [edge, edge, edge + (screen.cols * @fonts.cell_width), edge + (screen.rows * @fonts.cell_height)]
      end

      def draw_placement(placement, screen, view)
        image = placement.image
        left = view.padding + (placement.col * @fonts.cell_width) + placement.offset_x
        top = view.padding + ((placement.row - screen.viewport_top) * @fonts.cell_height) + placement.offset_y
        @pictures.set(:rectangle, left.to_f, top.to_f, placement.width.to_f * @fonts.cell_width,
                      placement.height.to_f * @fonts.cell_height)
        source = placement.source || [0, 0, image.width, image.height]
        source = source.zip(@images.step(image) * 2).map { |length, step| length.fdiv(step) }
        @pictures.set(:source, *source)
        @pictures.set(:limits, *limits(placement, source).map(&:to_f))
        Gl.bind_texture(Gl::TEXTURE_2D, @images[image])
        Gl.draw_arrays(Gl::TRIANGLE_STRIP, 0, 4)
      end

      # The first and the last pixel of the texture that may be seen: left, top, right, bottom.
      # Erasable images are shown as a whole at first. What is left of one after
      # text has cut it still blends with the pixels behind the cut, as before.
      def limits(placement, (x, y, width, height))
        if placement.erasable || placement.source.nil?
          columns, rows = @images.texture_size(placement.image)
          return [0, 0, columns - 1, rows - 1]
        end

        left, top = [x, y].map { |start| (start + ROUNDING_ERROR).floor }
        right, bottom = [x + width, y + height].map { |stop| (stop - ROUNDING_ERROR).ceil - 1 }
        [left, top, [right, left].max, [bottom, top].max]
      end

      def draw_selection(view)
        width = @fonts.cell_width
        height = @fonts.cell_height
        quads = view.selection.map do |_, column, count|
          @builder.rectangle(column * width, 0, count * width, height, @palette.selection)
        end
        draw_quads(quads.join, view.selection.map { |row, _| (row * height).to_f }.pack("f*"), view)
      end

      # Returns the rectangles of the cursor or of unfinished text.
      def build_cursor(terminal, view)
        screen = terminal.screen
        return "" if screen.y + screen.scroll_offset >= screen.rows
        return preedit_quads(screen, view.preedit) if view.preedit
        return "" unless view.cursor && terminal.cursor_visible?

        line = screen.lines[screen.y]
        column = screen.x
        # After a wide character in the last columns, the cursor is on its second half.
        column -= 1 if column.positive? && line.spacer?(column)
        width = @fonts.cell_width * (line.spacer?(column + 1) ? 2 : 1)
        cursor_quads(terminal.cursor_shape, line, column, width, view.focused)
      end

      def cursor_quads(shape, line, column, width, focused)
        x = column * @fonts.cell_width
        height = @fonts.cell_height
        thickness = @fonts.line_thickness
        style = line.styles[column]
        color, text_color = @builder.cursor_colors(style)
        return cursor_outline(x, width, height, thickness, color) unless focused

        case shape
        when :bar
          @builder.rectangle(x, 0, [thickness * 2, @fonts.cell_width / 2].min.clamp(1..), height, color)
        when :underline then @builder.rectangle(x, height - (thickness * 2), width, thickness * 2, color)
        else
          @builder.rectangle(x, 0, width, height, color) +
            @builder.cell_text(line.chars[column], style, text_color, x, width)
        end
      end

      def cursor_outline(x, width, height, thickness, color)
        [[x, 0, width, thickness], [x, height - thickness, width, thickness],
         [x, 0, thickness, height], [x + width - thickness, 0, thickness, height]]
          .map { |rectangle| @builder.rectangle(*rectangle, color) }.join
      end

      # Text that would leave the screen starts further to the left. Of a text
      # that is longer than a row, the end is visible, where the user writes.
      def preedit_quads(screen, preedit)
        clusters = preedit.each_grapheme_cluster.to_a
        room = screen.cols - clusters.sum { |cluster| Width.of(cluster) }
        room += Width.of(clusters.shift) while room.negative?
        x = screen.x.clamp(0, room) * @fonts.cell_width
        clusters.flat_map do |cluster|
          width = Width.of(cluster) * @fonts.cell_width
          char = cluster.length == 1 ? cluster.ord : cluster
          left = x
          x += width
          [@builder.rectangle(left, 0, width, @fonts.cell_height, @palette.background),
           @builder.rectangle(left, @fonts.underline_y, width, @fonts.line_thickness, @palette.cursor),
           @builder.character(char, Style::DEFAULT, @palette.foreground, left)]
        end.join
      end
    end
  end
end
