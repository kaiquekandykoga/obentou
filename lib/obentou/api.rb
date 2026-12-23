# frozen_string_literal: true

require "shellwords"

module Obentou
  # What scripts can do with a running terminal. Key bindings, hooks and
  # timers receive an instance.
  class Api
    # Actions that a key can be bound to by name.
    ACTIONS = %i[
      copy paste clear quit reload_config increase_font_size decrease_font_size reset_font_size scroll_page_up
      scroll_page_down scroll_to_top scroll_to_bottom toggle_fullscreen
    ].freeze
    FONT_SIZES = (4..200)

    # Nobody can read a warning when the terminal that started us is closed.
    def self.report(message)
      warn "obentou: #{message}"
    rescue SystemCallError, IOError
      nil
    end

    def initialize(app)
      @app = app
    end

    # -- The program -------------------------------------------------------

    # Sends text as if it was typed.
    def send_text(text)
      show_input
      @app.send_bytes(to_utf8(text))
    end

    def paste(text = @app.clipboard)
      text = to_utf8(text).dup.force_encoding(Encoding::UTF_8)
      text = text.b unless text.valid_encoding?
      # Control characters could run commands; a real tab or line is fine.
      text = text.gsub(/\r\n?|\n/, "\r").delete("\0-\b\v\f\x0E-\x1F\x7F")
      text = text.delete("\u0080-\u009F") if text.encoding == Encoding::UTF_8
      return if text.empty?

      show_input
      @app.send_bytes(@app.terminal.mode?(:bracketed_paste) ? "\e[200~#{text}\e[201~" : text)
    end

    def paste_path(path) = paste("#{path.valid_encoding? ? Shellwords.escape(path) : quote_bytes(path.b)} ")

    # -- The screen --------------------------------------------------------

    # Shows text, with any escape sequences, without sending it to the program.
    def display(text)
      @app.terminal.display(to_utf8(text))
      @app.redraw
    end

    # An image that is wider than the screen becomes smaller.
    def show_image(path)
      terminal = @app.terminal
      image = Graphics::Decoder.decode(File.binread(path))
      width = [image.width, cols * terminal.cell_width].min
      height = [image.height * width.fdiv(image.width), 1].max
      terminal.place_image(image, width:, height:, erasable: true)
      @app.redraw
    end

    def text = screen.visible_lines.map { |line| line.text.rstrip }.join("\n")
    def cursor = [screen.x, screen.y]
    def cols = screen.cols
    def rows = screen.rows
    def title = @app.terminal.title
    def cwd = @app.terminal.cwd

    # Removes everything but the line of the cursor. A program that uses the
    # full screen would not draw it again.
    def clear
      return if @app.terminal.alternate?

      screen.clear_above_cursor
      @app.selection = nil
      @app.redraw
    end

    # Positive numbers of lines go back in history. Parts of a line do not count.
    def scroll(lines)
      limit = screen.history.size
      screen.scroll_viewport(lines.clamp(-limit, limit).truncate)
      @app.redraw
    end

    def scroll_page_up = scroll([rows - 1, 1].max)
    def scroll_page_down = scroll(-[rows - 1, 1].max)
    def scroll_to_top = scroll(screen.history.size)
    def scroll_to_bottom = scroll(-screen.history.size)

    # -- The clipboard -----------------------------------------------------

    def selection = @app.selection&.text

    def copy(text = selection)
      @app.clipboard = text if text && !text.empty?
    end

    # -- Looks -------------------------------------------------------------

    def font_size = @app.font_size

    def font_size=(size)
      @app.font_size = size.clamp(FONT_SIZES)
    end

    def increase_font_size = self.font_size += 1
    def decrease_font_size = self.font_size -= 1
    def reset_font_size = self.font_size = @app.config.font_size

    def theme=(name)
      @app.terminal.palette.apply(@app.config.color_theme(Theme.fetch(name)))
      @app.redraw
    end

    # Saves what the window shows as a PNG file.
    def screenshot(path)
      image = @app.capture
      File.binwrite(path, Graphics::Png.encode(image.width, image.height, image.pixels))
    end

    # -- The application ---------------------------------------------------

    # Runs a block once, after some seconds.
    def after(seconds, &block)
      raise ArgumentError, "after needs a number of seconds, not #{seconds.inspect}" unless
        seconds.is_a?(Numeric) && seconds.finite?
      raise ArgumentError, "after needs a block" unless block

      @app.after(seconds, &block)
    end

    def open_link(address)
      start = -> { Process.spawn(Platform.opener, address, in: File::NULL, out: File::NULL, err: File::NULL) }
      # Bundler's settings are for this program, not for the ones it runs.
      Process.detach(defined?(Bundler) ? Bundler.with_unbundled_env(&start) : start.call)
    rescue SystemCallError, ArgumentError => e # A program can put a NUL byte into it.
      Api.report "cannot open #{address}: #{e.message}"
    end

    def toggle_fullscreen = @app.toggle_fullscreen
    def reload_config = @app.reload_config
    def quit = @app.quit

    private

    # Programs and the screen expect UTF-8. Bytes that are no text stay as they are.
    def to_utf8(text)
      return text if text.encoding == Encoding::BINARY || !text.valid_encoding?

      text.encode(Encoding::UTF_8, undef: :replace)
    end

    # Shellwords only knows valid text, but the name of a file can be any bytes.
    def quote_bytes(bytes) = "'#{bytes.gsub("'", "'\\\\''")}'"

    def screen = @app.terminal.screen

    def show_input
      @app.selection = nil
      scroll_to_bottom
    end
  end
end
