# frozen_string_literal: true

module Obentou
  module Input
    # The bar in which the user writes what to look for.
    class SearchDialog < Dialog
      # Characters. The bar lays out all of them for every frame.
      LIMIT = 300
      # The bar covers the last row.
      COVERED = 1
      WENT_AROUND = { end: "went on from the end", start: "went on from the start" }.freeze

      attr_reader :query, :regexp

      # +query+ is offered: typing replaces it.
      def initialize(terminal, query: "", regexp: false)
        super()
        @terminal = terminal
        @query = query
        @regexp = regexp
        @offered = true
        look
      end

      def action = :search
      def text? = true
      def waiting? = @search.searching?
      def current = @search.current

      def key(press, repeated: false)
        super
        case press.key
        when :return then press.shift? ? go(:next) : go(:previous)
        when :up then go(:previous)
        when :down then go(:next)
        when :backspace then change(@offered ? "" : @query.sub(/\X\z/, ""))
        else return control(press, repeated) if press.ctrl?
        end
        !press.key.is_a?(String) || press.super?
      end

      def again = go(:previous)

      def text(text)
        text = clean(text)
        change((@offered ? text : @query + text)[0, LIMIT]) unless text.empty?
      end

      def paste(text) = text(text.dup.force_encoding(Encoding::UTF_8).scrub.strip)

      # Looks at a small part of the history. A program can switch to another screen.
      def step
        look unless @search.on?(@terminal.screen)
        return false unless @search.step

        @search.reveal(covered: COVERED)
        true
      end

      def bar
        text = "Find#{" regexp" if @regexp}: #{@query}"
        size = text.each_grapheme_cluster.sum { |cluster| Width.of(cluster) }
        status = self.status
        [status ? "#{text}   #{status}" : text, size]
      end

      # They take some time on a dense screen, so they are kept as long as the
      # +version+ of the screen is the same.
      def highlights(version)
        key = [version, @search.object_id, @query, @regexp, current, @terminal.screen.viewport_top]
        return @highlights if key == @highlights_key

        @highlights_key = key
        @highlights = @search.on?(@terminal.screen) ? @search.highlights : []
      end

      private

      def control(press, repeated)
        case press.key
        when "r"
          @regexp = !@regexp unless repeated
          change(@query)
        when "u" then change("")
        end
        true
      end

      def go(direction)
        @offered = false
        @search.public_send(direction)
      end

      def change(query)
        @offered = false
        @query = query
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

      def clean(text) = text.scrub("").gsub(/[[:cntrl:]]+/, " ")
    end
  end
end
