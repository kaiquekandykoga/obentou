# frozen_string_literal: true

module Obentou
  module Input
    # Decides what a key, a click or the wheel does: run a binding, go to the
    # program, or change the selection and the scroll position.
    class Controller
      CLICK_MODES = { 1 => :cell, 2 => :word, 0 => :line }.freeze
      WHEEL_LINES = 3

      attr_writer :selection
      attr_reader :preedit

      def initialize(app)
        @app = app
        @encoder = KeyEncoder.new(alt_sends_escape: app.config.alt_sends_escape)
        @wheel = 0.0
      end

      # A program can switch to another screen, or start again with a new one.
      def selection = (@selection if @selection&.on?(terminal.screen))

      # Called before the events that arrived together are handled. The text of
      # a key is always among them: later text belongs to something else.
      def start_batch = @ignore_text = false

      def key(press)
        # SDL also reports the text of a key; ignore it when the key was used.
        @ignore_text = true
        return if @preedit # The input method is using the key.
        return @app.run_binding(press) if @app.binding?(press)

        bytes = @encoder.encode(press, terminal_modes)
        return @ignore_text = false unless bytes || press.super?

        send_input(bytes) if bytes
      end

      def text(text)
        ignored = @ignore_text && @preedit.nil?
        @preedit = nil
        send_input(text) unless ignored
      end

      def preedit=(text)
        # The finished text can arrive after the input method cleared this.
        @ignore_text = false
        @preedit = text.empty? ? nil : text
        @app.redraw
      end

      # Positions are in pixels from the first cell.
      def mouse_down(button, x, y, clicks, modifiers)
        cell = cell_at(x, y)
        @button = button
        return if open_link(button, cell, modifiers)
        return if report(:down, button, cell, modifiers)

        case button
        when :left then start_selection(cell, clicks)
        when :middle then @app.api.paste
        end
      end

      def mouse_move(x, y, modifiers)
        cell = cell_at(x, y)
        return if cell == @last_cell

        @last_cell = cell
        return if report(:move, @button, cell, modifiers)
        return unless @button == :left && selection

        selection.extend_to(*cell)
        @app.redraw
      end

      def mouse_up(button, x, y, modifiers)
        @button = nil
        return if report(:up, button, cell_at(x, y), modifiers)

        @app.api.copy if button == :left && @app.config.copies_on_select && selection && !selection.empty?
      end

      # +steps+ can be a part of a step; positive values go up.
      def wheel(steps, modifiers)
        @wheel = 0.0 if (@wheel * steps).negative? # The direction changed.
        @wheel += steps * WHEEL_LINES
        lines = @wheel.truncate
        return if lines.zero?

        @wheel -= lines
        scroll(lines, modifiers)
      end

      private

      def terminal = @app.terminal
      def terminal_modes = terminal.mode?(:app_cursor) ? [:app_cursor] : []

      def send_input(bytes)
        @selection = nil
        terminal.screen.scroll_viewport(-terminal.screen.scroll_offset)
        @app.send_bytes(bytes)
        @app.redraw
      end

      def cell_at(x, y)
        [(x / terminal.cell_width).floor.clamp(0, terminal.cols - 1),
         (y / terminal.cell_height).floor.clamp(0, terminal.rows - 1)]
      end

      # Shift keeps the mouse for the terminal, as in other terminals.
      def report(action, button, cell, modifiers)
        return false if terminal.mouse_tracking.nil? || modifiers.anybits?(KeyPress::SHIFT)

        bytes = MouseEncoder.encode(action, button, *cell, tracking: terminal.mouse_tracking,
                                                           sgr: terminal.mode?(:mouse_sgr), modifiers:)
        @app.send_bytes(bytes) if bytes
        true
      end

      def open_link(button, cell, modifiers)
        wanted = Platform.macos? ? KeyPress::SUPER : KeyPress::CTRL
        return false unless button == :left && modifiers.anybits?(wanted)

        link = LinkFinder.find(terminal.screen, *cell) or return false
        @app.api.open_link(link)
        true
      end

      def start_selection(cell, clicks)
        @selection = Selection.new(terminal.screen, *cell, mode: CLICK_MODES.fetch(clicks % 3))
        @app.redraw
      end

      def scroll(lines, modifiers)
        button = lines.positive? ? :wheel_up : :wheel_down
        if terminal.mouse_tracking && !modifiers.anybits?(KeyPress::SHIFT)
          lines.abs.times { report(:down, button, @last_cell || [0, 0], modifiers) }
        elsif terminal.alternate? && terminal.mode?(:alternate_scroll)
          key = KeyPress.new(key: lines.positive? ? :up : :down, modifiers: 0)
          @app.send_bytes(@encoder.encode(key, terminal_modes) * lines.abs)
        else
          terminal.screen.scroll_viewport(lines)
          @app.redraw
        end
      end
    end
  end
end
