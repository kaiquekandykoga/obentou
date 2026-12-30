# frozen_string_literal: true

module Obentou
  module Input
    # Decides what a click, a movement or the wheel does: go to the program, or
    # change the selection and the scroll position. Positions are in pixels from
    # the first cell.
    class Pointer
      CLICK_MODES = { 1 => :cell, 2 => :word, 0 => :line }.freeze
      WHEEL_LINES = 3

      def initialize(app, controller)
        @app = app
        @controller = controller
        @wheel = @sideways = 0.0
        @presses = {} # What the held buttons are for, the last one at the end.
        @place = [0, 0]
      end

      # A program can switch to another screen, or start again with a new one.
      def selection = (@selection if @selection&.on?(terminal.screen))

      # Only this one follows its screen.
      def selection=(selection)
        @selection&.unfollow
        @selection = selection
        selection&.follow
      end

      def down(button, x, y, clicks, modifiers)
        @presses.delete(button) # Its release can get lost.
        move_to(x, y)
        use = press(button, clicks, modifiers)
        @presses[button] = use if use
      end

      def move(x, y, modifiers)
        before = @last_cell
        place = @place
        move_to(x, y)
        button, use = @presses.to_a.last
        use = :program if button.nil? && program_wants_mouse?(modifiers)
        return if before == @last_cell && (use != :program || !pixels? || place == @place)
        return report(:move, button, modifiers) if use == :program

        @app.redraw if extend_selection
      end

      def up(button, x, y, modifiers)
        move_to(x, y)
        case @presses.delete(button)
        when :program then report(:up, button, modifiers)
        when :click then move_cursor
        when :selection then @app.api.copy if @app.config.copies_on_select && selection && !selection.empty?
        end
      end

      # The distances can be a part of a step. A touchpad reports a little of the
      # other direction all the time: only the larger distance counts.
      def wheel(up, modifiers, right = 0.0)
        # macOS turns the wheel of a mouse sideways while Shift is held.
        if up.zero? && Platform.macos? && modifiers.anybits?(KeyPress::SHIFT)
          up = -right
          right = 0.0
        end
        wanted = program_wants_mouse?(modifiers)
        if right.abs > up.abs
          @sideways = report_wheel(add(@sideways, right), :wheel_right, :wheel_left, modifiers) if wanted
          return
        end

        @wheel = add(@wheel, up)
        return @wheel = report_wheel(@wheel, :wheel_up, :wheel_down, modifiers) if wanted

        lines = (@wheel * WHEEL_LINES).truncate
        return if lines.zero?

        @wheel -= lines.fdiv(WHEEL_LINES)
        return follow_viewport { scroll(lines) } unless over_list?

        @controller.dialog.move(-lines)
        @app.redraw
      end

      # Another text is under the mouse after the block scrolled.
      def follow_viewport
        offset = terminal.screen.scroll_offset
        yield
        extend_selection unless terminal.screen.scroll_offset == offset
      end

      private

      def terminal = @app.terminal
      def pixels? = terminal.mode?(:mouse_pixels)

      def move_to(x, y)
        @place = [x.floor, y.floor]
        @last_cell = [(x / terminal.cell_width).floor.clamp(0, terminal.cols - 1),
                      (y / terminal.cell_height).floor.clamp(0, terminal.rows - 1)]
      end

      # Returns what the movement and the release of the button are for.
      def press(button, clicks, modifiers)
        return :nothing if button == :left && covered?
        return :link if open_link(button, modifiers)

        if program_wants_mouse?(modifiers)
          report(:down, button, modifiers)
          return :program
        end

        case button
        when :left
          start_selection(modifiers.anybits?(KeyPress::ALT) ? :block : CLICK_MODES.fetch(clicks % 3))
          clicks == 1 && modifiers.zero? ? :click : :selection
        when :middle
          @controller.paste
          :paste
        end
      end

      # Whether the bar of a dialog, or the list above it, hides the text under the
      # mouse, see Gpu::WindowRows.
      def covered?
        dialog = @controller.dialog or return false
        rows = dialog.list.size + (dialog.bar ? 1 : 0)
        @last_cell[1] >= terminal.rows - rows
      end

      # Whether the list of a dialog is under the mouse, which can have been still
      # since the start. The bar is below it.
      def over_list?
        size = @controller.list.size
        bar = terminal.rows - 1
        !@last_cell.nil? && @last_cell[1].between?(bar - size, bar - 1)
      end

      # Shift keeps the mouse for the terminal, as in other terminals. So does
      # the history, which the program knows nothing about, and a dialog.
      def program_wants_mouse?(modifiers)
        terminal.mouse_tracking && !modifiers.anybits?(KeyPress::SHIFT) && terminal.screen.scroll_offset.zero? &&
          @controller.dialog.nil?
      end

      def report(action, button, modifiers)
        x, y = pixels? ? pixel : cell
        bytes = MouseEncoder.encode(action, button, x, y, tracking: terminal.mouse_tracking, pixels: pixels?,
                                                          sgr: terminal.mode?(:mouse_sgr), modifiers:)
        @app.send_bytes(bytes) if bytes
      end

      # The mouse does not move when the window becomes smaller, and a button can
      # be held while the history is shown.
      def cell
        x, y = @last_cell || [0, 0]
        [x.clamp(0, terminal.cols - 1), (y - terminal.screen.scroll_offset).clamp(0, terminal.rows - 1)]
      end

      def pixel
        x, y = @place
        y -= terminal.screen.scroll_offset * terminal.cell_height
        [x.clamp(0, (terminal.cols * terminal.cell_width) - 1), y.clamp(0, (terminal.rows * terminal.cell_height) - 1)]
      end

      def open_link(button, modifiers)
        wanted = Platform.macos? ? KeyPress::SUPER : KeyPress::CTRL
        return false unless button == :left && modifiers.anybits?(wanted)

        link = LinkFinder.find(terminal.screen, *@last_cell, pane: panes&.area(*@last_cell)) or return false
        @app.api.open_link(link)
        true
      end

      # A block can go over any panes.
      def start_selection(mode)
        pane = panes&.at(*@last_cell) unless mode == :block
        self.selection = Selection.new(terminal.screen, *@last_cell, mode:, pane:)
        @app.redraw
      end

      def panes = Panes.of(terminal)

      # Returns nil when no button is held for a selection. A click is one from now on.
      def extend_selection
        button, use = @presses.to_a.last
        return unless %i[selection click].include?(use)

        @presses[button] = :selection
        selection&.extend_to(*@last_cell)
      end

      # For a click without a movement, at the prompt of a shell.
      def move_cursor
        return if terminal.mouse_tracking || terminal.screen.scroll_offset.positive? || @controller.dialog

        bytes = PromptClick.new(terminal, *@last_cell).bytes(encoder) or return
        self.selection = nil
        @app.send_bytes(bytes)
        @app.redraw
      end

      # What is left of the last step does not count in the other direction.
      def add(rest, distance) = (rest * distance).negative? ? distance : rest + distance

      # Programs decide how far a step goes. Returns the part of a step that is left.
      def report_wheel(distance, forward, back, modifiers)
        steps = distance.truncate
        steps.abs.times { report(:down, steps.positive? ? forward : back, modifiers) }
        distance - steps
      end

      def scroll(lines)
        if terminal.alternate? && terminal.mode?(:alternate_scroll) && @controller.dialog.nil?
          key = KeyPress.new(key: lines.positive? ? :up : :down, modifiers: 0)
          @app.send_bytes(encoder.encode(key) * lines.abs)
        else
          terminal.screen.scroll_viewport(lines)
          @app.redraw
        end
      end

      def encoder = KeyEncoder.for(terminal, @app.config)
    end
  end
end
