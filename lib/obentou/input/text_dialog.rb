# frozen_string_literal: true

module Obentou
  module Input
    # A dialog with a line of text in the bar that the user writes. Subclasses
    # say in +change+ what another text changes.
    class TextDialog < Dialog
      # Characters. The bar lays out all of them for every frame.
      LIMIT = 300

      attr_reader :query

      # +query+ is offered: typing replaces it.
      def initialize(query = "")
        super()
        @query = query
        @offered = true
      end

      def text? = true

      def key(press, repeated: false)
        super
        if press.key == :backspace then change(@offered ? "" : without_last(@query))
        elsif press.key == "u" && control?(press) then change("")
        end
        !press.key.is_a?(String) || press.ctrl? || press.super?
      end

      def text(text)
        text = clean(text)
        change(shorten(@offered ? text : @query + text)) unless text.empty?
      end

      def paste(text) = text(text.dup.force_encoding(Encoding::UTF_8).scrub.strip)

      def bar
        text = "#{label}: #{@query}"
        size = text.each_grapheme_cluster.sum { |cluster| Width.of(cluster) }
        status = self.status
        [status ? "#{text}   #{status}" : text, size]
      end

      private

      # What stands before the text.
      def label = raise(NotImplementedError)
      # What stands after it, or nil.
      def status = nil

      # With Shift, the letters are other chords.
      def control?(press) = press.ctrl? && !press.shift?

      def change(query)
        @offered = false
        @query = query
      end

      # The first character that is too much can belong to the ones before it.
      def shorten(text) = text.length > LIMIT ? without_last(text[0, LIMIT + 1]) : text

      # Clusters are counted from the start: two letters of three can be a flag.
      def without_last(text) = text.delete_suffix(text.grapheme_clusters.last.to_s)

      def clean(text) = text.scrub("").gsub(/[[:cntrl:]]+/, " ")
    end
  end
end
