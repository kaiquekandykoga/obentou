# frozen_string_literal: true

module Obentou
  class Window
    # Types the text of a held key again on macOS. Its input method would offer
    # accents instead as soon as it hears of a repeated key, and a setting of the
    # user for all programs cannot be overridden by one of them.
    #
    # SDL calls the watch of the window with a key, and only then gives the key to
    # the input method, unless nobody wants text. So this decides just in time.
    class HeldKey
      # The scancodes of Caps Lock and of the keys that change what others type.
      MODIFIERS = [57, *224..231].freeze

      def initialize(sdl = Native::Sdl)
        @sdl = sdl
        @asking = true # Whether SDL gives keys to the input method.
        @composing = false
        @repeats = [] # The text, or nil, of each repeated key that is in the queue.
      end

      # Takes a pointer to an event of SDL. It is called for every event.
      def watch(event)
        case event[0] | (event[1] << 8) # Macs are little-endian.
        when KEY_DOWN then event[13].zero? ? press(scancode_of(event)) : repeat(scancode_of(event))
        when KEY_UP then release(scancode_of(event))
        when TEXT_INPUT then @text << text_of(event) if @text && @typing
        when TEXT_EDITING then compose(!event[12].zero?)
        when LONG_TEXT_EDITING then compose(long_text?(event))
        end
      end

      # What to type for the repeated key that has just been read from the queue,
      # or nil when it has no text or the input method takes care of it.
      def next_text = @repeats.shift&.dup

      private

      def press(scancode)
        ask_input_method
        return if MODIFIERS.include?(scancode)

        @scancode = scancode
        # What the key commits is not its own text.
        @text = @composing ? nil : +""
        @typing = true
      end

      def repeat(scancode)
        @typing = false
        own = scancode == @scancode && @text && !@text.empty? && skip_input_method
        ask_input_method unless own
        @repeats << (@text if own)
      end

      # Another key can still be held.
      def release(scancode)
        ask_input_method
        @scancode = @text = nil if scancode == @scancode
      end

      def compose(composing)
        @composing = composing
        @text = nil if composing
      end

      def ask_input_method
        return if @asking

        @sdl.event_state(TEXT_INPUT, 1)
        @asking = true
      end

      # Returns false when it is not possible: SDL would also forget the text that
      # is in its queue.
      def skip_input_method
        return true unless @asking
        return false unless @sdl.has_event(TEXT_INPUT).zero?

        @sdl.event_state(TEXT_INPUT, 0)
        @asking = false
        true
      end

      def scancode_of(event) = event[16, 4].unpack1("l")
      def text_of(event) = event[12, 32].unpack1("Z*").force_encoding(Encoding::UTF_8).scrub

      def long_text?(event)
        text = Native::Sdl::Records::LongTextEditingEvent.new(event).text
        !text.null? && !text[0].zero?
      end
    end
  end
end
