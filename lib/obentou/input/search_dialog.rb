# frozen_string_literal: true

module Obentou
  module Input
    # The bar in which the user writes what to look for.
    class SearchDialog < TextDialog
      # The bar covers the last row.
      COVERED = 1
      WENT_AROUND = { end: "went on from the end", start: "went on from the start" }.freeze

      attr_reader :regexp

      def initialize(terminal, query: "", regexp: false)
        super(query)
        @terminal = terminal
        @regexp = regexp
        look
      end

      def action = :search
      def waiting? = @search.searching?
      def current = @search.current

      def key(press, repeated: false)
        case press.key
        when :return then press.shift? ? go(:next) : go(:previous)
        when :up then go(:previous)
        when :down then go(:next)
        when "r" then toggle_regexp if control?(press) && !repeated
        end
        super
      end

      def again = go(:previous)

      # Looks at a small part of the history. A program can switch to another screen.
      def step
        look unless @search.on?(@terminal.screen)
        return false unless @search.step

        @search.reveal(covered: COVERED)
        true
      end

      # They take some time on a dense screen, so they are kept as long as the
      # +version+ of the screen is the same.
      def highlights(version)
        return @highlights if @highlights_key == highlights_key(version)

        @highlights = @search.on?(@terminal.screen) ? @search.highlights : []
        @highlights_key = highlights_key(version) # The search can have another current match now.
        @highlights
      end

      private

      # What the highlights depend on.
      def highlights_key(version)
        [version, @search.object_id, @query, @regexp, current, @terminal.screen.viewport_top]
      end

      def label = @regexp ? "Find regexp" : "Find"

      def toggle_regexp
        @regexp = !@regexp
        change(@query)
      end

      def go(direction)
        @offered = false
        @search.public_send(direction)
      end

      def change(query)
        super
        @search.update(query, regexp: @regexp)
      end

      def look
        @search = Search.new(@terminal.screen)
        @search.update(@query, regexp: @regexp)
      end

      def status
        return @search.error if @search.error
        return if @query.empty?
        return "looking..." if waiting?
        return "no match" unless current

        covered? ? "in the last line, under this bar" : WENT_AROUND[@search.around]
      end

      # Nothing is below the last line, so it cannot scroll out from under the bar.
      def covered? = current[0] == @terminal.screen.viewport_top + @terminal.screen.rows - COVERED
    end
  end
end
