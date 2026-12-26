# frozen_string_literal: true

require_relative "terminal/modes"
require_relative "terminal/csi"
require_relative "terminal/osc"
require_relative "terminal/keyboard"
require_relative "terminal/device_control"
require_relative "terminal/notifications"
require_relative "terminal/shell_integration"
require_relative "terminal/graphics_protocols"

module Obentou
  # The terminal emulator: feeds program output to a screen. It knows nothing
  # about windows, fonts or processes; it reports through two callbacks.
  class Terminal
    include Csi
    include Osc
    include Keyboard
    include DeviceControl
    include Notifications
    include ShellIntegration
    include GraphicsProtocols

    SavedCursor = Data.define(:style, :charsets, :charset, :origin)

    # The printable range that the DEC special graphics set replaces.
    LINE_DRAWING_FROM = "_-~"
    LINE_DRAWING_TO = " ◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·"
    # The only character in which the British set differs from ASCII.
    BRITISH_FROM = "#"
    BRITISH_TO = "£"
    CHARSETS = { "0" => :line_drawing, "A" => :british }.freeze
    # What xterm, and in its own way the VT220, shows for a damaged character.
    SUBSTITUTE = "␦"
    NO_ATTRIBUTES = "22;23;24;25;27;28;29;55"
    STYLE_CACHE_LIMIT = 4096
    TAB_WIDTH = 8
    MIN_COLS = 2 # A wide character has to fit.

    attr_reader :screen, :palette, :title, :cwd, :cursor_shape, :cell_width, :cell_height, :images,
                :progress

    # +clock+ returns seconds and never goes back, +calendar+ the time of day.
    # +local_host+ is called with the name of a computer, which any program can
    # send, and returns whether it is this one. Without it, every name is.
    def initialize(cols:, rows:, history_limit: 10_000, palette: Palette.new, local_host: nil,
                   clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, calendar: -> { Time.now })
      cols = [cols, MIN_COLS].max
      rows = [rows, 1].max
      @primary = Screen.new(cols:, rows:, history_limit:)
      @alternate = Screen.new(cols:, rows:)
      @screen = @primary
      @palette = palette
      @clock = clock
      @calendar = calendar
      @local_host = local_host
      @parser = @active_parser = Parser.new(self)
      @images = Graphics::Store.new
      @cell_width = 8
      @cell_height = 16
      @default_cursor = :block
      @default_blink = true
      @title = ""
      @title_stack = []
      @style_cache = {}
      @style_count = 0
      @full_resets = 0
      reset_state
    end

    # -- Outside world -----------------------------------------------------

    # Called with bytes that must be sent to the program.
    def on_reply(&block) = @on_reply = block

    # Called with a name and arguments: :title, :bell, :cwd, :clipboard,
    # :notification, :progress, and :command_started and :command_finished with the
    # Command.
    def on_event(&block) = @on_event = block

    def feed(bytes) = @parser.feed(bytes)

    # Shows text that does not come from the program, whose output can have
    # ended inside a sequence, a character or a cluster. Callbacks can use it.
    # The program does not know about it, so its style and charsets come back, and
    # its modes do not garble the text. The same is true for the cursor and the
    # modes that it has saved, and for an image that it has only sent in part.
    def display(text)
      interrupted = @active_parser
      resets = @full_resets
      state = [@style, @charsets, @charset, @single_shift, @last_char, @kitty_command, @iterm_file]
      saved = [@saved_modes.dup, @saved_cursors.dup, @primary.saved_position, @alternate.saved_position]
      insert = @modes.delete?(:insert)
      cut = !mode?(:autowrap)
      toggle_mode(:autowrap, true) if cut
      @active_parser = Parser.new(self)
      @tail = @kitty_command = @iterm_file = nil
      reset_text_state
      @active_parser.feed(to_utf8(text))
    ensure
      @active_parser = interrupted
      @tail = @kitty_command = @iterm_file = nil
      if @full_resets == resets # Otherwise the text has also reset the program.
        @style, @charsets, @charset, @single_shift, @last_char, @kitty_command, @iterm_file = state
        @saved_modes, @saved_cursors, @primary.saved_position, @alternate.saved_position = saved
        @modes.add(:insert) if insert
        toggle_mode(:autowrap, false) if cut
      end
    end

    def resize(cols, rows)
      cols = [cols, MIN_COLS].max
      rows = [rows, 1].max
      return if cols == @screen.cols && rows == @screen.rows

      @tail = nil
      @primary.resize(cols, rows)
      @alternate.resize(cols, rows, reflow: false)
      extend_tab_stops
    end

    def set_cell_size(width, height)
      @cell_width = width
      @cell_height = height
    end

    # What the program chose stays until it asks for the default.
    def set_default_cursor(shape, blink:)
      @default_cursor = shape
      @default_blink = blink
      @cursor_shape = shape unless @shape_chosen
      switch_cursor_blink(blink) unless @blink_chosen
    end

    def cols = @screen.cols
    def rows = @screen.rows
    def alternate? = @screen.equal?(@alternate)
    def mode?(name) = @modes.include?(name)
    def cursor_visible? = mode?(:cursor_visible)
    def cursor_blink? = mode?(:cursor_blink)
    def synchronized? = mode?(:synchronized)

    def history_limit=(limit)
      @primary.history_limit = limit
    end

    # The mouse events a program wants: nil, :press, :click, :drag or :motion.
    def mouse_tracking = Modes::MOUSE_TRACKING.find { |name| mode?(name) }

    # -- Parser callbacks --------------------------------------------------

    def print(text)
      return print_shifted(text) if @single_shift

      case @charsets[@charset]
      when :line_drawing then text = text.tr(LINE_DRAWING_FROM, LINE_DRAWING_TO)
      when :british then text = text.tr(BRITISH_FROM, BRITISH_TO)
      end
      insert = mode?(:insert)
      simple = Width.simple?(text)
      # Text that needs no segmentation cannot continue a character of its kind.
      if @tail && !(simple && @tail.is_a?(Integer))
        text = continue_cluster(text, insert)
        return if text.empty?
      end
      if simple
        codes = text.codepoints
        @screen.write(codes, @style, insert:)
        @tail = @last_char = codes.last
      else
        Width.each_cluster(text) { |cluster| print_cluster(cluster, insert) }
      end
    end

    def execute(code)
      @tail = @last_char = nil
      case code
      when 0x07 then emit(:bell)
      when 0x08 then @screen.move_to(@screen.x - 1, @screen.y)
      when 0x09 then tab_forward(1)
      when 0x0A, 0x0B, 0x0C then linefeed
      when 0x0D then @screen.carriage_return
      when 0x0E then @charset = 1
      when 0x0F then @charset = 0
      when 0x1A then substitute
      end
    end

    def esc(intermediates, final)
      @tail = @last_char = nil
      case intermediates + final
      when "7" then save_cursor
      when "8" then restore_cursor
      when "D" then @screen.linefeed(@style.erased)
      when "E" then next_line
      when "H" then @tab_stops |= [@screen.x]
      when "M" then @screen.reverse_linefeed(@style.erased)
      when "Z" then primary_attributes([])
      when "c" then full_reset
      when "=" then @modes.add(:app_keypad)
      when ">" then @modes.delete(:app_keypad)
      when "#8" then alignment_test
      else change_charset(intermediates, final)
      end
    end

    def dcs(...)
      @tail = @last_char = nil
      super
    end

    def apc(...)
      @tail = @last_char = nil
      super
    end

    private

    # Bytes, like those of a program, are taken for UTF-8.
    def to_utf8(text)
      return text if text.encoding == Encoding::BINARY

      text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "\uFFFD")
    end

    def emit(name, *) = @on_event&.call(name, *)
    def reply(bytes) = @on_reply&.call(bytes)
    def terminator = @active_parser.terminator

    # Shows that something is wrong. As in xterm, this cannot be repeated.
    def substitute
      print(SUBSTITUTE)
      @last_char = nil
    end

    # A single shift changes the character set of one character.
    def print_shifted(text)
      charset = @charset
      @charset = @single_shift
      @single_shift = nil
      print(text[0])
      @charset = charset
      print(text[1..]) if text.length > 1
    end

    def print_cluster(cluster, insert, again: false)
      @tail = cluster
      if cluster.length > Line::CODEPOINT_LIMIT
        # Its last codepoint decides what can follow, even if it is not shown.
        shown = cluster[0, Line::CODEPOINT_LIMIT]
        @tail = shown + cluster[-1]
        cluster = shown
      end
      width = Width.of(cluster)
      return @screen.combine(cluster) if width.zero?

      @last_char = cluster.length == 1 ? cluster.ord : cluster.freeze
      again ? @screen.rewrite(@last_char, width, @style, insert:) : @screen.put(@last_char, width, @style, insert:)
    end

    # Input can be cut inside a cluster. When +text+ continues the last one,
    # that one is printed again as a whole. Returns the rest of the text.
    def continue_cluster(text, insert)
      tail = @tail.is_a?(Integer) ? @tail.chr(Encoding::UTF_8) : @tail
      cluster = (tail + text)[/\A\X/]
      lone = Width.lone_skin_tone(cluster, tail.length)
      cluster = cluster[0, lone] if lone
      added = cluster.length - tail.length
      return text unless added.positive?

      shown = Width.of(tail).positive?
      @screen.uncombine unless shown
      print_cluster(cluster, insert, again: shown)
      text[added..]
    end

    def linefeed
      @screen.linefeed(@style.erased)
      @screen.carriage_return if mode?(:newline)
    end

    def next_line
      @screen.linefeed(@style.erased)
      @screen.carriage_return
    end

    # As in xterm, the colors stay, and origin mode ends with the scroll region.
    def alignment_test
      change_style(NO_ATTRIBUTES)
      @modes.delete(:origin)
      @screen.fill("E".ord)
    end

    def change_charset(intermediates, final)
      case intermediates + final
      when "N", "O" then @single_shift = final == "N" ? 2 : 3
      when "n", "o" then @charset = final == "n" ? 2 : 3
      when /\A[()*+](.+)/ then designate_charset("()*+".index(intermediates[0]), Regexp.last_match(1))
      when %r{\A[-./]} then designate_charset("(-./".index(intermediates[0]), nil)
      end
    end

    # The names of some sets have two characters. Those that ESC - and the like
    # designate have 96, and all look like the plain one here.
    def designate_charset(index, name)
      @charsets = @charsets.dup
      @charsets[index] = CHARSETS.fetch(name, :ascii)
    end

    # -- Tabs --------------------------------------------------------------

    def default_tab_stops = Array.new((cols - 1) / TAB_WIDTH) { |index| (index + 1) * TAB_WIDTH }

    # Columns that were visible before keep what the program made of them.
    def extend_tab_stops
      @tab_stops |= default_tab_stops.select { |x| x >= @tab_columns }
      @tab_columns = [@tab_columns, cols].max
    end

    # In the last column, a tab does nothing: like in xterm, a wrap stays pending.
    def tab_forward(count)
      return if @screen.x == cols - 1

      stop = @tab_stops.select { |x| x > @screen.x }.min(count).last
      stop = cols - 1 if stop.nil? || @tab_stops.count { |x| x > @screen.x } < count
      @screen.move_to(stop, @screen.y)
    end

    def tab_backward(count)
      stops = @tab_stops.select { |x| x < @screen.x }.max(count)
      @screen.move_to(stops.size < count ? 0 : stops.last, @screen.y)
    end

    # -- State -------------------------------------------------------------

    def reset_state
      @modes = Modes.defaults
      @saved_modes = {}
      @palette.reversed = false
      reset_text_state
      @last_char = nil
      @saved_cursors = {}.compare_by_identity
      @tab_stops = default_tab_stops
      @tab_columns = cols
      @tail = nil # The last cluster, while text can still continue it.
      @kitty_command = @iterm_file = nil
      reset_keyboard
      @notifications = {}
      reset_cursor_shape
    end

    # How the next characters look.
    def reset_text_state
      @style = Style::DEFAULT
      @charsets = %i[ascii ascii ascii ascii]
      @charset = 0
      @single_shift = nil
    end

    def full_reset
      @full_resets += 1
      @screen = @primary = @primary.renew
      @alternate = @alternate.renew
      @palette.apply(@palette.theme)
      @images.clear
      remove_progress
      reset_state
    end

    def reset_cursor_shape
      @shape_chosen = @blink_chosen = false
      @cursor_shape = @default_cursor
      switch_cursor_blink(@default_blink)
    end

    def switch_cursor_blink(enabled)
      enabled ? @modes.add(:cursor_blink) : @modes.delete(:cursor_blink)
    end

    def save_cursor
      @screen.save_position
      @saved_cursors[@screen] = SavedCursor.new(style: @style, charsets: @charsets, charset: @charset,
                                                origin: mode?(:origin))
    end

    # A saved cursor knows nothing about the prompt that is printed now.
    def restore_cursor
      prompt = @style.prompt?
      saved = @saved_cursors[@screen]
      saved ? take_cursor(saved) : reset_cursor
      switch_prompt_style(prompt)
    end

    def take_cursor(saved)
      @style = saved.style
      @charsets = saved.charsets
      @charset = saved.charset
      toggle_mode(:origin, saved.origin)
      @screen.restore_position
    end

    def reset_cursor
      reset_text_state
      @modes.delete(:origin)
      @screen.move_to(0, 0)
    end

    # The block can make the style that does not come from +params+.
    def change_style(params, &)
      known = @style_cache[params]
      @style = (known && known[@style]) || remember_style(params, &)
    end

    # Changes a mark of the style, which no parameter does. The +name+ of the mark
    # takes the place of parameters in the cache.
    def toggle_mark(name)
      previous = @style
      change_style(name) { yield previous }
      # The style from before has to come back as the same object.
      @style_cache[name][@style] ||= previous
    end

    # Every hyperlink makes new styles, so all results count, not only the
    # parameters.
    def remember_style(params)
      if @style_count >= STYLE_CACHE_LIMIT
        @style_cache.clear
        @style_count = 0
      end
      @style_count += 1
      known = @style_cache[params] ||= {}.compare_by_identity
      known[@style] = block_given? ? yield : Sgr.apply(@style, params)
    end
  end
end
