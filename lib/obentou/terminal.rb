# frozen_string_literal: true

require_relative "terminal/modes"
require_relative "terminal/csi"
require_relative "terminal/osc"
require_relative "terminal/graphics_protocols"

module Obentou
  # The terminal emulator: feeds program output to a screen. It knows nothing
  # about windows, fonts or processes; it reports through two callbacks.
  class Terminal
    include Csi
    include Osc
    include GraphicsProtocols

    SavedCursor = Data.define(:style, :charsets, :charset, :origin)

    # The printable range that the DEC special graphics set replaces.
    LINE_DRAWING_FROM = "`-~"
    LINE_DRAWING_TO = "◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·"
    STYLE_CACHE_LIMIT = 4096
    TAB_WIDTH = 8
    MIN_COLS = 2 # A wide character has to fit.

    attr_reader :screen, :palette, :title, :cwd, :cursor_shape, :cell_width, :cell_height, :images

    def initialize(cols:, rows:, history_limit: 10_000, palette: Palette.new)
      cols = [cols, MIN_COLS].max
      rows = [rows, 1].max
      @primary = Screen.new(cols:, rows:, history_limit:)
      @alternate = Screen.new(cols:, rows:)
      @screen = @primary
      @palette = palette
      @parser = Parser.new(self)
      @images = Graphics::Store.new
      @cell_width = 8
      @cell_height = 16
      @default_cursor = :block
      @default_blink = true
      @title = ""
      @title_stack = []
      @style_cache = {}
      reset_state
    end

    # -- Outside world -----------------------------------------------------

    # Called with bytes that must be sent to the program.
    def on_reply(&block) = @on_reply = block

    # Called with a name and arguments: :title, :bell, :cwd, :clipboard.
    def on_event(&block) = @on_event = block

    def feed(bytes) = @parser.feed(bytes)

    def resize(cols, rows)
      cols = [cols, MIN_COLS].max
      rows = [rows, 1].max
      return if cols == @screen.cols && rows == @screen.rows

      @primary.resize(cols, rows)
      @alternate.resize(cols, rows, reflow: false)
      @tab_stops = default_tab_stops
    end

    def set_cell_size(width, height)
      @cell_width = width
      @cell_height = height
    end

    def set_default_cursor(shape, blink:)
      @default_cursor = shape
      @default_blink = blink
      reset_cursor_shape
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
      text = text.tr(LINE_DRAWING_FROM, LINE_DRAWING_TO) if @charsets[@charset] == :line_drawing
      insert = mode?(:insert)
      if Width.simple?(text)
        codes = text.codepoints
        @screen.write(codes, @style, insert:)
        @last_char = codes.last
      else
        text.each_grapheme_cluster { |cluster| print_cluster(cluster, insert) }
      end
    end

    def execute(code)
      case code
      when 0x07 then emit(:bell)
      when 0x08 then @screen.move_to(@screen.x - 1, @screen.y)
      when 0x09 then tab_forward(1)
      when 0x0A, 0x0B, 0x0C then linefeed
      when 0x0D then @screen.carriage_return
      when 0x0E then @charset = 1
      when 0x0F then @charset = 0
      end
    end

    def esc(intermediates, final)
      case intermediates + final
      when "7" then save_cursor
      when "8" then restore_cursor
      when "D" then @screen.linefeed(@style.erased)
      when "E" then next_line
      when "H" then @tab_stops |= [@screen.x]
      when "M" then @screen.reverse_linefeed(@style.erased)
      when "c" then full_reset
      when "=" then @modes.add(:app_keypad)
      when ">" then @modes.delete(:app_keypad)
      when "#8" then @screen.lines.each { |line| line.write(0, [69] * cols, Style::DEFAULT) }
      when /\A[()](.)/ then designate_charset(intermediates == "(" ? 0 : 1, final)
      end
    end

    private

    def emit(name, *) = @on_event&.call(name, *)
    def reply(bytes) = @on_reply&.call(bytes)

    def print_cluster(cluster, insert)
      cluster = cluster[0, Line::CODEPOINT_LIMIT] if cluster.length > Line::CODEPOINT_LIMIT
      width = Width.of(cluster)
      return @screen.combine(cluster) if width.zero?

      @last_char = cluster.length == 1 ? cluster.ord : cluster.freeze
      @screen.put(@last_char, width, @style, insert:)
    end

    def linefeed
      @screen.linefeed(@style.erased)
      @screen.carriage_return if mode?(:newline)
    end

    def next_line
      @screen.linefeed(@style.erased)
      @screen.carriage_return
    end

    def designate_charset(index, final)
      @charsets = @charsets.dup
      @charsets[index] = final == "0" ? :line_drawing : :ascii
    end

    # -- Tabs --------------------------------------------------------------

    def default_tab_stops = (TAB_WIDTH...@screen.cols).step(TAB_WIDTH).to_a

    def tab_forward(count)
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
      @style = Style::DEFAULT
      @charsets = %i[ascii ascii]
      @charset = 0
      @last_char = nil
      @saved_cursors = {}.compare_by_identity
      @tab_stops = default_tab_stops
      reset_cursor_shape
    end

    def full_reset
      @screen = @primary
      cols = @screen.cols
      rows = @screen.rows
      @primary = Screen.new(cols:, rows:, history_limit: @primary.history_limit)
      @alternate = Screen.new(cols:, rows:)
      @screen = @primary
      @palette.apply(@palette.theme)
      @images.clear
      reset_state
    end

    def reset_cursor_shape
      @cursor_shape = @default_cursor
      toggle_mode(:cursor_blink, @default_blink)
    end

    def save_cursor
      @screen.save_position
      @saved_cursors[@screen] = SavedCursor.new(style: @style, charsets: @charsets, charset: @charset,
                                                origin: mode?(:origin))
    end

    def restore_cursor
      saved = @saved_cursors[@screen]
      return @screen.move_to(0, 0) unless saved

      @style = saved.style
      @charsets = saved.charsets
      @charset = saved.charset
      toggle_mode(:origin, saved.origin)
      @screen.restore_position
    end

    def change_style(params)
      @style_cache.clear if @style_cache.size > STYLE_CACHE_LIMIT
      known = @style_cache[params] ||= {}.compare_by_identity
      @style = known[@style] ||= Sgr.apply(@style, params)
    end
  end
end
