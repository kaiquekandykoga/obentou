# frozen_string_literal: true

module Obentou
  class Terminal
    # Control sequences: "CSI prefix parameters intermediates final".
    module Csi
      # Sequence without its parameters => method that receives the parameters.
      SEQUENCES = {
        "@" => :insert_blanks, "A" => :cursor_up, "B" => :cursor_down, "C" => :cursor_right, "D" => :cursor_left,
        "E" => :cursor_next_line, "F" => :cursor_previous_line, "G" => :cursor_column, "H" => :cursor_position,
        "I" => :tabs, "J" => :erase_display, "K" => :erase_line, "L" => :insert_lines, "M" => :delete_lines,
        "P" => :delete_chars, "S" => :scroll_up, "T" => :scroll_down_or_track, "^" => :scroll_down,
        "X" => :erase_chars, "Z" => :back_tabs,
        "`" => :cursor_column, "a" => :cursor_right, "b" => :repeat, "c" => :primary_attributes,
        "d" => :cursor_row, "e" => :cursor_row_forward, "f" => :cursor_position, "g" => :clear_tabs,
        "h" => :enable_modes, "l" => :disable_modes, "n" => :status_report, "r" => :scroll_region,
        "s" => :save_cursor_sequence,
        "t" => :window_operation, "u" => :restore_cursor_sequence, "?h" => :enable_private_modes,
        "?l" => :disable_private_modes, "?s" => :save_private_modes,
        "?r" => :restore_private_modes, "?n" => :private_status_report, "?J" => :erase_display_selectively,
        "?K" => :erase_line_selectively, "\"q" => :select_protection,
        "?S" => :graphics_attributes, "?$p" => :report_private_mode,
        "$p" => :report_mode, ">c" => :secondary_attributes, ">q" => :report_version, " q" => :select_cursor,
        "!p" => :soft_reset, "?u" => :report_keyboard_flags, ">u" => :push_keyboard_flags,
        "<u" => :pop_keyboard_flags, "=u" => :change_keyboard_flags
      }.freeze

      PARAMETER_LIMIT = 65_535
      # Each has two codes: one that blinks and one that does not.
      CURSOR_SHAPES = %i[block underline bar].freeze

      def csi(prefix, params, intermediates, final)
        @tail = nil
        last_char = @last_char
        @last_char = nil # As in xterm, it is only repeated right after it was printed.
        return change_style(params) if final == "m" && prefix.empty? && intermediates.empty?

        name = SEQUENCES["#{prefix}#{intermediates}#{final}"] or return
        name == :repeat ? repeat(last_char, numbers(params)) : send(name, numbers(params))
      end

      # Tells a program that wants to know it how large the screen is now.
      def report_size
        return unless mode?(:resize_reports)

        reply("\e[48;#{rows};#{cols};#{rows * @cell_height};#{cols * @cell_width}t")
      end

      # Tells a program that wants to know it whether the theme is dark now.
      def report_color_scheme = mode?(:theme_updates) && reply_color_scheme

      private

      # Only colors and underlines have parameters with parts ("4:3"). As in
      # xterm, any other sequence with them is treated as if it had none.
      def numbers(params)
        return [] if params.include?(":")

        params.split(";").map { |param| [param.to_i, PARAMETER_LIMIT].min }
      end

      # A missing count and a count of zero both mean one.
      def count(params) = [params[0] || 1, 1].max

      def cursor_up(params) = @screen.move_by(0, -count(params))
      def cursor_down(params) = @screen.move_by(0, count(params))
      def cursor_right(params) = @screen.move_by(count(params), 0)
      def cursor_left(params) = @screen.move_by(-count(params), 0)
      def cursor_column(params) = @screen.move_to(count(params) - 1, @screen.y)
      def cursor_row(params) = move_cursor(@screen.x, count(params) - 1)
      def cursor_position(params) = move_cursor([params[1].to_i, 1].max - 1, count(params) - 1)

      # Like in xterm, this sets the row, so the scroll region does not stop it.
      def cursor_row_forward(params) = move_cursor(@screen.x, reported_row + count(params))

      def cursor_next_line(params)
        cursor_down(params)
        @screen.carriage_return
      end

      def cursor_previous_line(params)
        cursor_up(params)
        @screen.carriage_return
      end

      # In origin mode, rows count from the top of the scroll region.
      def move_cursor(x, y)
        y = (y + @screen.top).clamp(@screen.top, @screen.bottom) if mode?(:origin)
        @screen.move_to(x, y)
      end

      def tabs(params) = tab_forward(count(params))
      def back_tabs(params) = tab_backward(count(params))

      def clear_tabs(params)
        case params[0].to_i
        when 0 then @tab_stops -= [@screen.x]
        when 3 then @tab_stops = []
        end
      end

      def insert_blanks(params) = @screen.insert_chars(count(params), @style.erased)
      def delete_chars(params) = @screen.delete_chars(count(params), @style.erased)
      def erase_chars(params) = @screen.erase_chars(count(params), @style.erased)
      def insert_lines(params) = @screen.insert_lines(count(params), @style.erased)
      def delete_lines(params) = @screen.delete_lines(count(params), @style.erased)
      def scroll_up(params) = @screen.scroll_up(count(params), @style.erased)

      def scroll_down(params) = @screen.scroll_down(count(params), @style.erased)

      # With a zero, or more parameters, this is about the highlight mouse
      # tracking of xterm.
      def scroll_down_or_track(params)
        scroll_down(params) unless params.size > 1 || params[0]&.zero?
      end

      def erase_line(params, selective: false)
        mode = params[0].to_i
        @screen.erase_line(mode, @style.erased, selective:) if mode <= 2
      end

      def erase_display(params, selective: false)
        case mode = params[0].to_i
        when 0..2 then @screen.erase_display(mode, @style.erased, selective:)
        when 3 then @primary.clear_history # Also while the alternate screen, which has none, is shown.
        end
      end

      # DECSEL and DECSED keep what DECSCA protects.
      def erase_line_selectively(params) = erase_line(params, selective: true)
      def erase_display_selectively(params) = erase_display(params, selective: true)

      def select_protection(params)
        code = params[0].to_i
        enabled = code == 1
        return if code > 2 || @style.protected? == enabled

        toggle_mark(:protected) { |style| style.protect(enabled) }
      end

      def repeat(char, params)
        return unless char

        width = Width.of(char.is_a?(String) ? char : char.chr(Encoding::UTF_8))
        @screen.repeat(char, width, visible_count(count(params), width), @style, insert: mode?(:insert))
      end

      # Once the screen is full, only the place where the last row ends changes.
      def visible_count(count, width)
        in_row = cols / width
        full = in_row * (rows + 1)
        count > full ? full + ((count - full) % in_row) : count
      end

      def scroll_region(params)
        top = count(params) - 1
        bottom = params[1].to_i.zero? ? rows - 1 : [params[1], rows].min - 1
        return if top >= bottom

        @screen.set_region(top, bottom)
        move_cursor(0, 0)
      end

      def save_cursor_sequence(_params) = save_cursor
      def restore_cursor_sequence(_params) = restore_cursor

      # -- Modes -----------------------------------------------------------

      def enable_modes(params) = params.each { |code| toggle_mode(Modes::ANSI[code], true) }
      def disable_modes(params) = params.each { |code| toggle_mode(Modes::ANSI[code], false) }
      def enable_private_modes(params) = params.each { |code| toggle_mode(Modes::PRIVATE[code], true) }
      def disable_private_modes(params) = params.each { |code| toggle_mode(Modes::PRIVATE[code], false) }

      def toggle_mode(name, enabled)
        return unless name

        # As in xterm, switching any tracking off ends all of it, but only the active encoding can be switched off.
        @modes.subtract(Modes::MOUSE_TRACKING) if Modes::MOUSE_TRACKING.include?(name)
        @modes.subtract(Modes::MOUSE_ENCODING) if enabled && Modes::MOUSE_ENCODING.include?(name)
        enabled ? @modes.add(name) : @modes.delete(name)
        case name
        when :reverse_video then @palette.reversed = enabled
        when :origin then move_cursor(0, 0)
        when :autowrap then [@primary, @alternate].each { |screen| screen.autowrap = enabled }
        when :cursor_blink then @blink_chosen = true
        when :resize_reports then report_size
        when :saved_cursor then enabled ? save_cursor : restore_cursor
        when *Modes::ALTERNATE_SCREEN
          enabled ? @modes.merge(Modes::ALTERNATE_SCREEN) : @modes.subtract(Modes::ALTERNATE_SCREEN)
          switch_screen(name, enabled)
        end
      end

      # XTSAVE. The value of mode 1048 is the cursor.
      def save_private_modes(params)
        params.each do |code|
          name = saved_name(code) or next
          name == :saved_cursor ? save_cursor : @saved_modes[name] = mode?(name)
        end
      end

      # XTRESTORE. What was never saved stays: xterm takes it for "off", which
      # would hide the cursor and end automatic wrapping.
      def restore_private_modes(params)
        params.each do |code|
          name = saved_name(code)
          if name == :saved_cursor then restore_cursor if @saved_cursors.key?(@screen)
          elsif @saved_modes.key?(name) then restore_mode(name, @saved_modes[name])
          end
        end
      end

      # Switching off a tracking that is not active would end the active one.
      def restore_mode(name, enabled)
        toggle_mode(name, enabled) if enabled || mode?(name) || !Modes::MOUSE_TRACKING.include?(name)
      end

      # As in xterm, the modes of the alternate screen share one value. Restoring
      # it only switches the screen, like mode 47: nothing is cleared, and the
      # cursor stays.
      def saved_name(code)
        name = Modes::PRIVATE[code]
        Modes::ALTERNATE_SCREEN.include?(name) ? :alternate : name
      end

      # Like in xterm, mode 1049 also does the rest when the screen is already shown.
      def switch_screen(name, alternate)
        with_cursor = name == :alternate_saved
        save_cursor if with_cursor && alternate
        if alternate != alternate? || (with_cursor && alternate)
          show_screen(alternate, clear: name == (alternate ? :alternate_saved : :alternate_clear))
        end
        # Clearing the screen cancels a pending wrap, but not on the primary screen: see Display#behind_program.
        @screen.move_to(@screen.x, @screen.y) if with_cursor
        restore_cursor if with_cursor && !alternate
      end

      def show_screen(alternate, clear:)
        previous = @screen
        @screen = alternate ? @alternate : @primary
        @alternate.erase_display(2, @style.erased) if clear
        @screen.continue_at(previous)
      end

      def report_mode(params) = reply_mode("", params[0].to_i, Modes::ANSI)

      def report_private_mode(params)
        code = params[0].to_i
        return reply("\e[?#{code};3$y") if Modes::ALWAYS_SET.include?(code)

        reply_mode("?", code, Modes::PRIVATE)
      end

      def reply_mode(prefix, code, names)
        name = names[code]
        state = if name then mode?(name) ? 1 : 2
                else 0
                end
        reply("\e[#{prefix}#{code};#{state}$y")
      end

      # -- Reports ---------------------------------------------------------

      # A VT220 with sixel images (4), colors (22) and a clipboard to write (52).
      def primary_attributes(params) = params[0].to_i.zero? && reply("\e[?62;4;22;52c")
      def secondary_attributes(params) = params[0].to_i.zero? && reply("\e[>1;100;0c")
      def report_version(params) = params[0].to_i.zero? && reply("\eP>|obentou #{VERSION}\e\\")

      def status_report(params)
        case params[0]
        when 5 then reply("\e[0n")
        when 6 then reply("\e[#{cursor_report}R")
        end
      end

      def private_status_report(params)
        case params[0]
        when 6 then reply("\e[?#{cursor_report}R")
        when 15 then reply("\e[?13n") # There is no printer.
        when 25 then reply("\e[?20n") # The function keys are not locked.
        when 26 then reply("\e[?27;1n") # The keyboard is a North American one.
        when 996 then reply_color_scheme
        end
      end

      # The theme counts, and not a background that a program chose.
      def reply_color_scheme = reply("\e[?997;#{@palette.theme.dark? ? 1 : 2}n")

      # A program can restore a cursor that is above the scroll region.
      def cursor_report = "#{[reported_row, 0].max + 1};#{@screen.x + 1}"

      # The row as programs count it: see #move_cursor.
      def reported_row = mode?(:origin) ? @screen.y - @screen.top : @screen.y

      def window_operation(params)
        case params[0]
        when 14 then reply("\e[4;#{rows * @cell_height};#{cols * @cell_width}t")
        when 16 then reply("\e[6;#{@cell_height};#{@cell_width}t")
        when 18 then reply("\e[8;#{rows};#{cols}t")
        when 22 then @title_stack = [*@title_stack, @title].last(10) if window_title?(params)
        when 23 then change_title(@title_stack.pop || @title) if window_title?(params)
        end
      end

      # 0 means both titles, 1 only that of the icon, and 2 only that of the window.
      def window_title?(params) = [0, 2].include?(params[1].to_i)

      # Tells programs how many colors and pixels a sixel image can have.
      def graphics_attributes(params)
        item = params[0].to_i
        value = case item
                when 1 then Graphics::Sixel::COLOR_REGISTERS
                when 2 then "#{cols * @cell_width};#{rows * @cell_height}"
                end
        status = value ? graphics_status(item, params[1]) : 1
        reply("\e[?#{item};#{status};#{status.zero? ? value : 0}S")
      end

      # As in xterm: 0 is success, 2 an unknown action, and 3 a failure. The
      # number of colors is fixed, so resetting it succeeds.
      def graphics_status(item, action)
        case action
        when 1, 4 then 0
        when 2 then item == 1 ? 0 : 3
        when 3 then 3
        else 2
        end
      end

      def select_cursor(params)
        code = params[0].to_i
        return reset_cursor_shape if code.zero?
        return if code > 6

        @shape_chosen = true
        @cursor_shape = CURSOR_SHAPES[(code - 1) / 2]
        toggle_mode(:cursor_blink, code.odd?)
      end

      def soft_reset(_params)
        kept = Modes::KEPT_BY_SOFT_RESET
        @modes = (Modes.defaults - kept) | (@modes & kept)
        reset_text_state
        @saved_cursors.delete(@screen)
        toggle_mode(:autowrap, true)
        @screen.set_region(0, rows - 1)
        reset_cursor_shape
      end
    end
  end
end
