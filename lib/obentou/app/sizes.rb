# frozen_string_literal: true

module Obentou
  class App
    # Fits the fonts, the terminal and the program to the window.
    module Sizes
      # The size of the window changes its scale by a little, when a point is no
      # whole number of pixels.
      SCALE_ERROR = 0.01

      private

      # Pixels per point. A window without a size, such as a minimized one, has
      # none: it will get the last one back.
      def scale
        scale = @window.scale
        scale.finite? && scale.positive? ? scale : @scale || 1.0
      end

      def open_fonts(config, size)
        Font::Collection.new(size: (size * scale).round, family: config.font_family,
                             line_height: config.line_height, ligatures: config.ligatures)
      rescue Font::NotFound => e
        raise e.class, "#{e.message} (#{config.font_place})" if config.font_place

        raise
      end

      # A font that is missing must not keep the user out: the one of the system
      # is used from now on.
      def open_first_fonts
        open_fonts(@config, @font_size)
      rescue Font::NotFound => e
        raise unless @config.font_family

        @problems << e.message
        @config.forget_font
        open_fonts(@config, @font_size)
      end

      def use_fonts(fonts)
        @fonts&.close
        @fonts = @renderer.fonts = fonts
        @scale = scale
        @terminal.set_cell_size(fonts.cell_width, fonts.cell_height)
        redraw
      end

      def padding = (@config.padding * scale).round
      def grid_pixels = [@terminal.cols * @fonts.cell_width, @terminal.rows * @fonts.cell_height]

      # The pixels of a window for so many cells, and for the status bar below them.
      def grid_size(cols, rows)
        rows += @status_bar.rows
        [(cols * @fonts.cell_width) + (padding * 2), (rows * @fonts.cell_height) + (padding * 2)]
      end

      # The size in points for the cells of the configuration.
      def window_size = grid_size(@config.columns, @config.rows).map { |pixels| (pixels / scale).ceil }

      # Gives the terminal as many cells as fit in the window.
      def fit_grid
        width, height = @window.pixel_size
        return unless width.positive? && height.positive?

        # The window can move to another display.
        use_fonts(open_fonts(@config, @font_size)) if (scale - @scale).abs > SCALE_ERROR
        cols = (width - (padding * 2)) / @fonts.cell_width
        rows = ((height - (padding * 2)) / @fonts.cell_height) - @status_bar.rows
        redraw
        before = [@terminal.cols, @terminal.rows]
        @terminal.resize(cols, rows)
        resize_session
        return if before == [@terminal.cols, @terminal.rows]

        @input.selection = nil
        @status_bar.change
        run_hooks(:resize, @terminal.cols, @terminal.rows)
      end

      # A mistake in the configuration must not keep the user out: the login shell
      # runs instead.
      def open_session(command)
        start_program(command, @first_directory)
      rescue Error => e
        raise if command.nil? || @command_required

        @problems << e.message
        open_session(nil)
      end

      # A directory that cannot be entered any more is no reason to run nothing.
      def start_program(command, directory)
        env = { RemoteControl::VARIABLE => @remote.path }.merge(@config.environment)
        Session.new(command:, cols: @terminal.cols, rows: @terminal.rows, env:, directory:, pixels: grid_pixels) do
          @window.wake_up
        end
      rescue Error
        raise unless directory

        start_program(command, nil)
      end

      # Programs that draw images need the size in pixels too, which can change
      # without the grid.
      def resize_session
        size = [@terminal.cols, @terminal.rows, grid_pixels]
        return if size == @session_size

        @session_size = size
        @session&.resize(@terminal.cols, @terminal.rows, pixels: grid_pixels)
        @terminal.report_size
      end

      # macOS does not return to the main loop until the mouse is released.
      def resize_while_dragging
        fit_grid
        draw
        show_title
        write_clipboard
      end
    end
  end
end
