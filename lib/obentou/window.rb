# frozen_string_literal: true

require_relative "window/geometry"
require_relative "window/held_key"

module Obentou
  # A window with an OpenGL context. Turns SDL events into plain arrays such as
  # [:key, KeyPress, :press] or [:resize].
  class Window
    Sdl = Native::Sdl

    EVENT_SIZE = 64
    QUIT = 0x100
    WINDOW = 0x200
    KEY_DOWN = 0x300
    KEY_UP = 0x301
    TEXT_EDITING = 0x302
    TEXT_INPUT = 0x303
    LONG_TEXT_EDITING = 0x305
    MOUSE_MOTION = 0x400
    MOUSE_DOWN = 0x401
    MOUSE_UP = 0x402
    MOUSE_WHEEL = 0x403
    DROP_FILE = 0x1000
    DROP_TEXT = 0x1001
    WAKE_UP = 0x8000

    WINDOW_EVENTS = { 3 => [:redraw], 6 => [:resize], 12 => [:focus, true], 13 => [:focus, false] }.freeze
    BUTTONS = { 1 => :left, 2 => :middle, 3 => :right }.freeze
    IBEAM_CURSOR = 1
    # The first version of SDL that tells the precise distance of the wheel.
    PRECISE_WHEEL = [2, 0, 18].freeze
    # In milliseconds. While SDL waits, Ruby cannot handle a signal that should end the program.
    LONGEST_WAIT = 500
    # In points. SDL 2 does not tell the borders on macOS, where a window has only this one.
    MACOS_TITLE_BAR = 28
    # Exceptions and Thread#kill, which is none, have to wait.
    UNINTERRUPTED = { Object => :never }.freeze

    HINTS = {
      "SDL_IME_SHOW_UI" => "1", "SDL_IME_SUPPORT_EXTENDED_TEXT" => "1",
      "SDL_VIDEO_ALLOW_SCREENSAVER" => "1", "SDL_APP_NAME" => "obentou",
      "SDL_VIDEO_X11_WMCLASS" => "obentou", "SDL_VIDEO_WAYLAND_WMCLASS" => "obentou",
      "SDL_VIDEO_X11_NET_WM_BYPASS_COMPOSITOR" => "0", "SDL_NO_SIGNAL_HANDLERS" => "1"
    }.freeze

    def initialize(width:, height:, title:, hidden: false, vsync: false)
      Sdl.load
      HINTS.each { |name, value| Sdl.set_hint(name, value) }
      Sdl.set_hint("SDL_MAC_BACKGROUND_APP", "1") if hidden
      open_window(width, height, title, hidden)
      self.vsync = vsync
      @held_key = HeldKey.new if Platform.macos?
      watch_events
      Sdl.start_text_input
      Sdl.set_cursor(Sdl.create_system_cursor(IBEAM_CURSOR))
      @event = "\0".b * EVENT_SIZE
      @wake_up = [WAKE_UP].pack("L").ljust(EVENT_SIZE, "\0")
    end

    def close
      Sdl.del_event_watch(@watch, nil) if @watch
      Sdl.gl_delete_context(@context) if @context
      Sdl.destroy_window(@window) if @window
      Sdl.gl_unload_library
      Sdl.quit
    end

    def title=(title)
      Sdl.set_window_title(@window, to_c(title))
    end

    # Whether swap waits for the screen.
    def vsync=(enabled)
      Sdl.gl_set_swap_interval(enabled ? 1 : 0)
    end

    # Whether Option chooses accents and other characters, as it does on macOS, or
    # is only a modifier. Other systems have no such key.
    def option_composes=(enabled)
      @held_key&.option_composes = enabled
    end

    # Sizes in pixels, which are smaller than points on dense displays.
    def pixel_size = pair { |width, height| Sdl.gl_get_drawable_size(@window, width, height) }
    def size = pair { |width, height| Sdl.get_window_size(@window, width, height) }
    def resize(width, height) = Sdl.set_window_size(@window, width, height)
    def scale = pixel_size[0].fdiv(size[0])
    def swap = Sdl.gl_swap_window(@window)

    def toggle_fullscreen
      windowed = current_geometry
      change_fullscreen(!fullscreen?, windowed)
    end

    # In full screen, the place is the one from before, if it is known.
    def geometry = fullscreen? ? (@windowed || current_geometry).with(fullscreen: true) : current_geometry

    # Puts the window there, or near it when it would be out of reach. A hidden
    # window stays out of full screen, which could show it.
    def geometry=(geometry)
      place = geometry.fit(usable_areas)
      resize(place.width, place.height)
      if place.x
        Sdl.set_window_position(@window, place.x, place.y)
      else
        x, y = position
        place = place.with(x:, y:)
      end
      change_fullscreen(geometry.fullscreen && !flag?(Sdl::WINDOW_HIDDEN), place)
    end

    # Tells the input method where to show its candidates, in points.
    def text_area=(rectangle)
      Sdl.set_text_input_rect(rectangle.pack("l4"))
    end

    def clipboard
      pointer = Sdl.get_clipboard_text
      return "" if pointer.null?

      take_string(pointer).scrub
    end

    def clipboard=(text)
      Sdl.set_clipboard_text(to_c(text))
    end

    def modifiers = Input::KeyPress.modifiers_from_sdl(Sdl.get_mod_state)

    # Calls the block as soon as the size changes, even while the system keeps
    # wait_events from returning because the user is dragging an edge.
    def on_resize(&block)
      @resized = block
    end

    # Interrupts wait_events. Safe to call from any thread, also from one that is
    # killed meanwhile: it would leave from within the watch, which SDL calls with
    # a lock that nobody would unlock any more.
    def wake_up = Thread.handle_interrupt(UNINTERRUPTED) { Sdl.push_event(@wake_up.dup) }

    # Waits up to +timeout+ milliseconds (nil: no limit) and returns the events
    # that are there. Returns earlier, without any, when the wait is long.
    def wait_events(timeout)
      return [] if Sdl.wait_event_timeout(@event, [timeout, LONGEST_WAIT].compact.min).zero?

      events = [translate(@event), repeated_text(@event)]
      events.push(translate(@event), repeated_text(@event)) while Sdl.poll_event(@event) == 1
      events.compact
    end

    private

    def position = pair { |x, y| Sdl.get_window_position(@window, x, y) }
    def flag?(flag) = Sdl.get_window_flags(@window).allbits?(flag)
    def fullscreen? = flag?(Sdl::WINDOW_FULLSCREEN_DESKTOP)

    def current_geometry
      x, y = position
      width, height = size
      Geometry.new(x:, y:, width:, height:, fullscreen: false)
    end

    # Remembers where the window is without full screen.
    def change_fullscreen(enabled, windowed)
      Sdl.set_window_fullscreen(@window, enabled ? Sdl::WINDOW_FULLSCREEN_DESKTOP : 0) if enabled != fullscreen?
      @windowed = enabled ? windowed : nil
    end

    # Where the content of the window can be, with its borders still on a display.
    def usable_areas
      top, left, bottom, right = borders
      Sdl.get_num_video_displays.clamp(0..).times.filter_map do |display|
        bounds = "\0".b * 16
        next unless Sdl.get_display_usable_bounds(display, bounds).zero?

        x, y, width, height = bounds.unpack("l4")
        [x + left, y + top, width - left - right, height - top - bottom]
      end
    end

    # The top, left, bottom and right one. Not every system knows them.
    def borders
      sizes = Array.new(4) { "\0".b * 4 }
      unless Sdl.get_window_borders_size(@window, *sizes).zero?
        return [Platform.macos? ? MACOS_TITLE_BAR : 0, 0, 0, 0]
      end

      sizes.map { |size| size.unpack1("l") }
    end

    # Nothing stays open when a part of it fails.
    def open_window(width, height, title, hidden)
      Sdl.check(Sdl.init(Sdl::INIT_VIDEO))
      choose_context
      Sdl.load_opengl
      flags = Sdl::WINDOW_OPENGL | Sdl::WINDOW_RESIZABLE | Sdl::WINDOW_ALLOW_HIGHDPI
      flags |= Sdl::WINDOW_HIDDEN if hidden
      center = Sdl::WINDOW_POSITION_UNDEFINED
      @window = Sdl.check(Sdl.create_window(title, center, center, width, height, flags))
      @context = Sdl.check(Sdl.gl_create_context(@window))
    rescue Error
      close
      raise
    end

    def choose_context
      { Sdl::GL_CONTEXT_MAJOR_VERSION => 3, Sdl::GL_CONTEXT_MINOR_VERSION => 3,
        Sdl::GL_CONTEXT_PROFILE_MASK => Sdl::GL_CONTEXT_PROFILE_CORE,
        Sdl::GL_CONTEXT_FLAGS => Sdl::GL_CONTEXT_FORWARD_COMPATIBLE,
        Sdl::GL_DOUBLEBUFFER => 1, Sdl::GL_DEPTH_SIZE => 0 }.each do |attribute, value|
        Sdl.gl_set_attribute(attribute, value)
      end
    end

    # SDL calls the watch while it handles an event, and on the thread that sends
    # it: wake_up can be called from any.
    def watch_events
      main = Thread.current
      @watch = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_INT, [Fiddle::TYPE_VOIDP] * 2) do |_, event|
        watch(event) if Thread.current == main
        1
      end
      Sdl.add_event_watch(@watch, nil)
    end

    def watch(event)
      @held_key&.watch(event)
      @resized&.call if resize_event?(event)
    end

    def resize_event?(event)
      event[0, 4].unpack1("L") == WINDOW && WINDOW_EVENTS[event[12, 1].ord] == [:resize]
    end

    def pair
      first = "\0".b * 4
      second = "\0".b * 4
      yield first, second
      [first.unpack1("l"), second.unpack1("l")]
    end

    def translate(event)
      case event.unpack1("L")
      when QUIT then [:quit]
      when WINDOW then WINDOW_EVENTS[event.getbyte(12)]
      when KEY_DOWN then key_event(event, event.getbyte(13).zero? ? :press : :repeat)
      when KEY_UP then key_event(event, :release)
      when TEXT_INPUT then [:text, text_of(event)]
      when TEXT_EDITING then [:preedit, text_of(event)]
      when LONG_TEXT_EDITING then long_preedit_event(event)
      when MOUSE_MOTION then [:mouse_move, *event.unpack("l2", offset: 20)]
      when MOUSE_DOWN then mouse_event(:mouse_down, event)
      when MOUSE_UP then mouse_event(:mouse_up, event)
      when MOUSE_WHEEL then wheel_event(event)
      when DROP_FILE then [:drop, dropped_string(event)]
      when DROP_TEXT then dropped_string(event) && nil # It has no use, but is ours to free.
      end
    end

    # What a repeated key types when the input method was not asked.
    def repeated_text(event)
      return if @held_key.nil? || event.unpack1("L") != KEY_DOWN || event.getbyte(13).zero?

      text = @held_key.next_text
      [:text, text] if text
    end

    # SDL takes UTF-8 up to the first zero. Scripts can have text in any encoding.
    def to_c(text)
      text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
      text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).scrub.delete("\0")
    end

    def text_of(event) = event.unpack1("Z32", offset: 12).force_encoding(Encoding::UTF_8).scrub

    # Text that does not fit in the usual event, since version 2.0.22 of SDL.
    def long_preedit_event(event)
      record = Sdl::Records::LongTextEditingEvent.new(Fiddle::Pointer[event])
      [:preedit, take_string(record.text).scrub]
    end

    # Reads a string that SDL has left to us.
    def take_string(pointer)
      pointer.to_s.force_encoding(Encoding::UTF_8).tap { Sdl.free(pointer) }
    end

    def key_event(event, action)
      scancode, symbol, modifiers = event.unpack("l2S", offset: 16)
      press = Input::KeyPress.from_sdl(symbol, modifiers, scancode)
      [:key, press, action] if press
    end

    def mouse_event(name, event)
      button = BUTTONS[event.getbyte(16)]
      x, y = event.unpack("l2", offset: 20)
      [name, button, x, y, event.getbyte(18)] if button
    end

    # Touchpads report parts of a step. The steps already have the direction
    # that the user chose: SDL_MOUSEWHEEL_FLIPPED only tells that it differs
    # from the one of the device. The distance to the right is left out when there
    # is none.
    def wheel_event(event)
      right = wheel_steps(event, 16, 28)
      up = wheel_steps(event, 20, 32)
      right.zero? ? [:wheel, up] : [:wheel, up, right]
    end

    def wheel_steps(event, whole, precise)
      steps = event.unpack1("f", offset: precise) if precise_wheel?
      steps.nil? || steps.zero? ? event.unpack1("l", offset: whole).to_f : steps
    end

    def precise_wheel? = Sdl.version.nil? || (Sdl.version <=> PRECISE_WHEEL) >= 0

    def dropped_string(event) = take_string(Fiddle::Pointer.new(event.unpack1("J", offset: 8)))
  end
end
