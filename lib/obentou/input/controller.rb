# frozen_string_literal: true

require "forwardable"

module Obentou
  module Input
    # Decides what a key does: run a binding, go to the program, or go to the
    # dialog that is open. Each key reaches one of them, exactly once, unless the
    # system has used it.
    class Controller
      extend Forwardable

      # The actions that a key does not repeat while it is held.
      ONCE = %i[toggle_fullscreen reload_config].freeze

      attr_reader :preedit

      def_delegators :@pointer, :selection, :selection=, :wheel
      def_delegator :@pointer, :down, :mouse_down
      def_delegator :@pointer, :move, :mouse_move
      def_delegator :@pointer, :up, :mouse_up

      def initialize(app)
        @app = app
        @pointer = Pointer.new(app, self)
        @held = {} # The keys that the program knows, and will want to be told the release of.
        @used = {} # The held keys that something else has used.
      end

      # Called before the events that arrived together are handled. The text of
      # a key is always among them: later text belongs to something else.
      def start_batch = @ignore_text = false

      # Called after them: a key that still waits for its text has none.
      def end_batch
        press, action = take_waiting
        send_key(press, action) if press
      end

      # +action+ is :press, :repeat or :release.
      def key(press, action = :press)
        return release(press) if action == :release
        return silent_key(press, action) if press.silent?

        end_batch
        # SDL also reports the text of a key; ignore it when the key was used.
        @ignore_text = true
        return if @preedit # The input method is using the key.

        [@used, @held].each { |keys| keys.delete(name_of(press)) } if action == :press
        return @used[name_of(press)] = true if use(press, action)
        # It is still held since it did something else.
        return if @used.key?(name_of(press))
        return @waiting = [press, action] if encoder.needs_text?(press, action:)

        send_key(press, action)
      end

      def text(text)
        press, action = take_waiting
        if press
          @ignore_text = false # There can be more, when it is long.
          return send_key(press, action, text:)
        end

        ignored = @ignore_text && @preedit.nil?
        @preedit = nil
        return if ignored
        return type_in_dialog(text) if dialog

        bytes = encoder.encode_text(text)
        send_input(bytes) if bytes
      end

      def preedit=(text)
        return if dialog && !dialog.text?

        # The finished text can arrive after the input method cleared this. But
        # some clear it after every key, also when there was nothing.
        @ignore_text = false if @preedit || !text.empty?
        @waiting = nil unless text.empty?
        @preedit = text.empty? ? nil : text
        show_cursor if @preedit && dialog.nil?
        @app.redraw
      end

      # Tells the program that no key is held any more: the window does not hear
      # of the releases when it has lost the focus, and a dialog keeps them.
      def release_keys
        @held.each_value { |known| send_release(known.with(modifiers: 0)) }
        @held.clear
      end

      # The input method does not always say that its unfinished text has gone, and
      # while there is some, it gets all keys.
      def lose_focus
        release_keys
        self.preedit = ""
      end

      # What the user pastes: a dialog comes before the program.
      def paste
        dialog ? paste_in_dialog(@app.clipboard) : @app.api.paste
      end

      # A file that the user drops on the window.
      def drop(path)
        dialog ? paste_in_dialog(path) : @app.api.paste_path(path)
      end

      # -- Dialogs ---------------------------------------------------------

      # The one that is open, or nil.
      def dialog = (@dialog if @dialog&.open?)

      # Begins to search, or goes on with the search that is open.
      def search
        if dialog.is_a?(SearchDialog)
          dialog.again
        else
          show(@search = SearchDialog.new(terminal, query: @search&.query || "", regexp: @search&.regexp || false))
        end
        @app.redraw
      end

      # Shows labels, if there is something to choose.
      def hints
        return if dialog.is_a?(HintDialog)

        actions = @app.config.hints
        dialog = HintDialog.new(terminal, actions.keys) { |hint| follow(hint, actions[hint.pattern]) }
        show(dialog) if dialog.open?
      end

      # Runs the block when the user agrees. +kind+ is for asks?.
      def ask(kind, question, &) = show(Question.new(kind, question, &))
      def asks?(kind) = dialog.is_a?(Question) && dialog.kind == kind

      # Runs the block with the value of the ListDialog::Entry that the user picks.
      def choose(entries, title:, action: nil, &) = show(ListDialog.new(terminal, entries, title:, action:, &))

      # Offers all that can be done, or closes the palette that is open.
      def command_palette
        if dialog&.action == :command_palette
          dialog.again
          return @app.redraw
        end

        choose(CommandPalette.new(@app).entries, title: "Commands", action: :command_palette) do |run|
          @pointer.follow_viewport(&run)
        end
      end

      # Called in every round of the main loop.
      def step
        @app.redraw if dialog&.step
      end

      def labels = dialog&.labels || []
      def list = dialog&.list || []
      # +version+ changes whenever the screen does.
      def highlights(version) = dialog&.highlights(version) || []

      private

      def terminal = @app.terminal
      def encoder = KeyEncoder.for(terminal, @app.config)
      def take_waiting = @waiting.tap { @waiting = nil }

      # The modifiers and the locks can change while a key is held, and with them
      # what a key of the keypad does.
      def name_of(press) = press.place || press.layout_key

      def show(dialog)
        release_keys
        @waiting = @preedit = nil
        @dialog = dialog
        @app.redraw
      end

      # Returns true when the key is not for the program.
      def use(press, action)
        return use_in_dialog(press, action == :repeat) if dialog
        return @app.system_shortcut?(press) unless @app.binding?(press)
        return true if action == :repeat && ONCE.include?(@app.binding_for(press))

        @pointer.follow_viewport { @app.run_binding(press) }
        true
      end

      # Escape is the way out of every dialog, whatever it does elsewhere.
      def use_in_dialog(press, repeated)
        case (@app.binding_for(press) unless press.key == :escape && press.modifiers.zero?)
        when :quit then @app.run_binding(press) unless repeated
        when :paste then paste
        when *(:copy if selected?) then @app.run_binding(press)
        when *dialog.action then dialog.again unless repeated
        else @ignore_text = dialog.key(press, repeated:)
        end
        @app.redraw
        true
      end

      # The mouse can select text while a dialog is open.
      def selected? = !selection.nil? && !selection.empty?

      def type_in_dialog(text)
        dialog.text(text)
        @app.redraw
      end

      def paste_in_dialog(text)
        dialog.paste(text)
        @app.redraw
      end

      def follow(hint, block)
        if block then @app.guard("hint") { block.call(@app.api, hint.text) }
        elsif hint.kind == :link then @app.api.open_link(hint.text)
        else @app.api.copy(hint.text)
        end
      end

      # These do nothing on their own, but some programs want to know.
      def silent_key(press, action)
        return if dialog || (bytes = encoder.encode(press, action:)).nil?

        end_batch
        hold(press)
        @app.send_bytes(bytes)
      end

      def release(press)
        @used.delete(name_of(press))
        known = @held.delete(name_of(press)) or return

        end_batch
        send_release(known.with(modifiers: press.modifiers, locks: press.locks))
      end

      # Only keys that were sent as such are held: whatever is held with them now,
      # they do not type.
      def send_release(press)
        bytes = encoder.encode(press, action: :release, typed: false)
        @app.send_bytes(bytes) if bytes
      end

      def hold(press)
        @held[name_of(press)] ||= press if encoder.releases?
      end

      def send_key(press, action, text: nil)
        bytes = encoder.encode(press, action:, text:)
        # Without them, the text that follows belongs to the key.
        return @ignore_text &&= press.super? unless bytes

        hold(press) unless encoder.only_text?(press, text)
        send_input(bytes)
      end

      def send_input(bytes)
        self.selection = nil
        show_cursor
        @app.send_bytes(bytes)
        @app.redraw
      end

      def show_cursor = terminal.screen.scroll_viewport(-terminal.screen.scroll_offset)
    end
  end
end
