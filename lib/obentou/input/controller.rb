# frozen_string_literal: true

module Obentou
  module Input
    # Decides what a key, a click or the wheel does: run a binding, go to the
    # program, or change the selection and the scroll position.
    class Controller
      CLICK_MODES = { 1 => :cell, 2 => :word, 0 => :line }.freeze
      WHEEL_LINES = 3
      # The modes that change what a key sends.
      KEY_MODES = %i[app_cursor newline].freeze

      attr_writer :selection
      attr_reader :preedit

      def initialize(app)
        @app = app
        @wheel = 0.0
        @presses = {} # What the held buttons are for, the last one at the end.
      end

      # A program can switch to another screen, or start again with a new one.
      def selection = (@selection if @selection&.on?(terminal.screen))

      # Called before the events that arrived together are handled. The text of
      # a key is always among them: later text belongs to something else.
      def start_batch = @ignore_text = false

      # Called after them: a key that still waits for its text has none.
      def end_batch
        _, bytes = take_waiting
        send_input(bytes) if bytes
      end

      def key(press)
        end_batch
        # SDL also reports the text of a key; ignore it when the key was used.
        @ignore_text = true
        return if @preedit # The input method is using the key.
        return follow_viewport { @app.run_binding(press) } if @app.binding?(press)

        bytes = encoder.encode(press, terminal_modes)
        return @ignore_text = false unless bytes || press.super?
        return @waiting = [press, bytes] if bytes && waits_for_text?(press)

        send_input(bytes) if bytes
      end

      def text(text)
        press, bytes = take_waiting
        return send_input(with_text(press, bytes, text)) if press

        ignored = @ignore_text && @preedit.nil?
        @preedit = nil
        send_input(text) unless ignored
      end

      def preedit=(text)
        # The finished text can arrive after the input method cleared this. But
        # some clear it after every key, also when there was nothing.
        @ignore_text = false if @preedit || !text.empty?
        @waiting = nil unless text.empty?
        @preedit = text.empty? ? nil : text
        show_cursor if @preedit
        @app.redraw
      end

      # Positions are in pixels from the first cell.
      def mouse_down(button, x, y, clicks, modifiers)
        @presses.delete(button) # Its release can get lost.
        @last_cell = cell_at(x, y)
        use = press(button, @last_cell, clicks, modifiers)
        @presses[button] = use if use
      end

      def mouse_move(x, y, modifiers)
        cell = cell_at(x, y)
        return if cell == @last_cell

        @last_cell = cell
        button, use = @presses.to_a.last
        use = :program if button.nil? && program_wants_mouse?(modifiers)
        return report(:move, button, cell, modifiers) if use == :program
        return unless use == :selection && selection

        selection.extend_to(*cell)
        @app.redraw
      end

      def mouse_up(button, x, y, modifiers)
        @last_cell = cell_at(x, y)
        case @presses.delete(button)
        when :program then report(:up, button, @last_cell, modifiers)
        when :selection then @app.api.copy if @app.config.copies_on_select && selection && !selection.empty?
        end
      end

      # +steps+ can be a part of a step; positive values go up.
      def wheel(steps, modifiers)
        @wheel = 0.0 if (@wheel * steps).negative? # The direction changed.
        @wheel += steps
        return report_wheel(modifiers) if program_wants_mouse?(modifiers)

        lines = (@wheel * WHEEL_LINES).truncate
        return if lines.zero?

        @wheel -= lines.fdiv(WHEEL_LINES)
        follow_viewport { scroll(lines) }
      end

      private

      def terminal = @app.terminal
      def terminal_modes = KEY_MODES.select { |name| terminal.mode?(name) }

      def send_input(bytes)
        @selection = nil
        show_cursor
        @app.send_bytes(bytes)
        @app.redraw
      end

      def take_waiting = @waiting.tap { @waiting = nil }

      # The right Alt can be AltGr, and which sign Shift gives depends on the
      # keyboard. On a Mac, Option chooses another character in any case, and so
      # does Ctrl a control character.
      def waits_for_text?(press)
        return false if press.ctrl? || !press.key.is_a?(String)

        press.right_alt || (press.alt? && press.shift? && !Platform.macos?)
      end

      def with_text(press, bytes, text)
        return "\e#{text}" unless press.right_alt

        # Another text than the one of the key: this was AltGr and not Alt.
        bytes.casecmp?("\e#{text}") ? bytes : text
      end

      def show_cursor = terminal.screen.scroll_viewport(-terminal.screen.scroll_offset)

      def cell_at(x, y)
        [(x / terminal.cell_width).floor.clamp(0, terminal.cols - 1),
         (y / terminal.cell_height).floor.clamp(0, terminal.rows - 1)]
      end

      # Another text is under the mouse after the block scrolled.
      def follow_viewport
        offset = terminal.screen.scroll_offset
        yield
        return if terminal.screen.scroll_offset == offset || @presses.values.last != :selection

        selection&.extend_to(*@last_cell)
      end

      def encoder = KeyEncoder.new(alt_sends_escape: @app.config.alt_sends_escape)

      # Returns what the movement and the release of the button are for.
      def press(button, cell, clicks, modifiers)
        return :link if open_link(button, cell, modifiers)

        if program_wants_mouse?(modifiers)
          report(:down, button, cell, modifiers)
          return :program
        end

        case button
        when :left
          start_selection(cell, clicks)
          :selection
        when :middle
          @app.api.paste
          :paste
        end
      end

      # Shift keeps the mouse for the terminal, as in other terminals. So does
      # the history, which the program knows nothing about.
      def program_wants_mouse?(modifiers)
        terminal.mouse_tracking && !modifiers.anybits?(KeyPress::SHIFT) && terminal.screen.scroll_offset.zero?
      end

      def report(action, button, cell, modifiers)
        x, y = cell
        # The mouse did not move since the window became smaller.
        x = x.clamp(0, terminal.cols - 1)
        # A button can be held while the history is shown.
        y = (y - terminal.screen.scroll_offset).clamp(0, terminal.rows - 1)
        bytes = MouseEncoder.encode(action, button, x, y, tracking: terminal.mouse_tracking,
                                                          sgr: terminal.mode?(:mouse_sgr), modifiers:)
        @app.send_bytes(bytes) if bytes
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

      # Programs decide how far a step goes.
      def report_wheel(modifiers)
        steps = @wheel.truncate
        @wheel -= steps
        button = steps.positive? ? :wheel_up : :wheel_down
        steps.abs.times { report(:down, button, @last_cell || [0, 0], modifiers) }
      end

      def scroll(lines)
        if terminal.alternate? && terminal.mode?(:alternate_scroll)
          key = KeyPress.new(key: lines.positive? ? :up : :down, modifiers: 0)
          @app.send_bytes(encoder.encode(key, terminal_modes) * lines.abs)
        else
          terminal.screen.scroll_viewport(lines)
          @app.redraw
        end
      end
    end
  end
end
