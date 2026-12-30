# frozen_string_literal: true

require "shellwords"
require_relative "api/command"

module Obentou
  # What scripts can do with a running terminal. Key bindings, hooks and
  # timers receive an instance.
  class Api
    # Actions that a key can be bound to by name.
    ACTIONS = %i[
      copy paste clear quit reload_config increase_font_size decrease_font_size reset_font_size scroll_page_up
      scroll_page_down scroll_to_top scroll_to_bottom toggle_fullscreen search hints tmux_sessions
      previous_prompt next_prompt select_output copy_output command_palette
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

    # Without a text, this is the user, who may not know what the clipboard has.
    def paste(text = nil)
      return send_paste(clean_paste(text)) if text

      text = clean_paste(@app.clipboard)
      return send_paste(text) unless @app.config.confirms_paste && text.include?("\r") && !bracketed_paste?

      lines = text.chomp.count("\r") + 1
      question = lines == 1 ? "Paste 1 line? It may run at once." : "Paste #{lines} lines? They may run at once."
      @app.ask(:paste, "#{question}  return: paste   escape: cancel") { send_paste(text) }
    end

    def paste_path(path) = paste("#{quote_path(path)} ")

    # -- The screen --------------------------------------------------------

    # Shows text, with any escape sequences, without sending it to the program.
    # While a program uses the full screen, the text and images of scripts are
    # behind it, and appear when it ends. A notification is seen at once.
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
      terminal.behind_program { terminal.place_image(image, width:, height:, erasable: true) }
      @app.redraw
    end

    def text = screen.visible_lines.map { |line| line.text.rstrip }.join("\n")
    def cursor = [screen.x, screen.y]
    def cols = screen.cols
    def rows = screen.rows
    def title = @app.terminal.title
    def cwd = @app.terminal.cwd

    # Removes everything but the line of the cursor. A program that uses the
    # full screen would not draw it again. In a pane of tmux, its history goes too.
    def clear = @app.in_pane(:clear) { clear_screen }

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

    # -- Commands: for shells that mark their prompts ----------------------

    # Those that have begun and are still in the history, and the last ones in the
    # panes of tmux, oldest first.
    def commands = Command.known(@app.terminal).map { |command| Command.wrap(@app.terminal, command) }

    # The newest one, or nil.
    def last_command = commands.last

    # These go through the pane when tmux runs in the window.
    def previous_prompt = @app.in_pane(:previous_prompt) { scroll_to_previous_prompt }
    def next_prompt = @app.in_pane(:next_prompt) { scroll_to_next_prompt }

    # Selects what the last command that has ended has written.
    def select_output
      from, to = last_output
      return unless from

      @app.selection = Input::Selection.between(screen, from, to)
      @app.redraw
    end

    def copy_output
      from, to = last_output
      copy(screen.text_between(from, to)) if from
    end

    # -- What takes the keyboard -------------------------------------------

    # In a pane of tmux, this is the search of tmux, which knows its history.
    def search = @app.in_pane(:search) { @app.search }
    def hints = @app.hints
    def command_palette = @app.command_palette

    # Goes to a session, window or pane of the tmux in the window. When none runs
    # there, the shell attaches to the session that the user picks.
    def tmux_sessions = @app.tmux_sessions

    # Shows a list to pick from, and runs the block with the item that the user
    # chooses. Nothing happens when the list is empty or the user leaves it.
    def choose(items, title: "Choose", &block)
      raise ArgumentError, "choose needs a list, not #{items.inspect}" unless items.is_a?(Enumerable)
      raise ArgumentError, "choose needs a block" unless block

      items = items.to_a
      @app.choose(items, title, &block) unless items.empty?
    end

    # -- The clipboard -----------------------------------------------------

    # The selected text, or nil. A click alone selects nothing.
    def selection
      selection = @app.selection
      selection.text unless selection.nil? || selection.empty?
    end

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
      @app.show_theme(Theme.fetch(name))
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

    # Shows a notification of the desktop. When there are many, some are dropped.
    def notify(body, title: "obentou") = @app.notify(to_utf8(title.to_s), to_utf8(body.to_s))

    def toggle_fullscreen = @app.toggle_fullscreen
    def reload_config = @app.reload_config
    def quit = @app.quit

    private

    def bracketed_paste? = @app.terminal.mode?(:bracketed_paste)

    # Control characters could run commands; a real tab or line is fine.
    def clean_paste(text)
      text = to_utf8(text).dup.force_encoding(Encoding::UTF_8)
      text = text.b unless text.valid_encoding?
      text = text.gsub(/\r\n?|\n/, "\r").delete("\0-\b\v\f\x0E-\x1F\x7F")
      text.encoding == Encoding::UTF_8 ? text.delete("\u0080-\u009F") : text
    end

    def send_paste(text)
      return if text.empty?

      show_input
      @app.send_bytes(bracketed_paste? ? "\e[200~#{text}\e[201~" : text)
    end

    def clear_screen
      return if @app.terminal.alternate?

      screen.clear_above_cursor
      @app.selection = nil
      @app.redraw
    end

    def scroll_to_previous_prompt
      prompt = prompt_rows.reverse_each.find { |row| row < screen.viewport_top }
      scroll(screen.viewport_top - prompt) if prompt
    end

    def scroll_to_next_prompt
      prompt = prompt_rows.find { |row| row > screen.viewport_top }
      prompt ? scroll(screen.viewport_top - prompt) : scroll_to_bottom
    end

    def prompt_rows = screen.commands.map { |command| command.prompt[0] }

    # Where the output of the last command that has ended begins and ends, or
    # nil. The history can have lost its first lines. The rows are those of the
    # primary screen: a program that uses the full screen has other text there.
    def last_output
      return if @app.terminal.alternate?

      commands = [*screen.commands, @app.terminal.last_command].compact.uniq
      command = commands.reverse_each.find { |known| known.output && known.finish } or return
      from = [command.output, [screen.base - screen.history.size, 0]].max
      [from, command.finish] if (from <=> command.finish).negative?
    end

    # Programs and the screen expect UTF-8. Bytes that are no text stay as they are.
    def to_utf8(text)
      return text if text.encoding == Encoding::BINARY || !text.valid_encoding?

      text.encode(Encoding::UTF_8, undef: :replace)
    end

    # Shellwords only knows valid text, but the name of a file can be any bytes.
    def quote_path(path)
      return quote_controls(path) if path.scrub.match?(/[[:cntrl:]]/)

      path.valid_encoding? ? Shellwords.escape(path) : "'#{path.b.gsub("'", "'\\\\''")}'"
    end

    # A control character in the name of a file would do something, and pasting
    # removes it. zsh, bash and ksh read codes instead. They also know "!" as a
    # command, in some kinds of quotes.
    def quote_controls(path)
      quoted = path.each_char.map do |char|
        next char.sub(/[\\']/) { |sign| "\\#{sign}" } if char.valid_encoding? && !char.match?(/[[:cntrl:]!]/)

        char.bytes.map { |byte| format("\\%03o", byte) }.join
      end
      "$'#{quoted.join}'"
    end

    def screen = @app.terminal.screen

    def show_input
      @app.selection = nil
      scroll_to_bottom
    end
  end
end
