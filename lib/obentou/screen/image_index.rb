# frozen_string_literal: true

module Obentou
  class Screen
    # What is known about the images of a screen until one of them changes. A
    # program can cut an image into a thousand pieces, and then every look at all
    # of them takes longer than what most sequences do.
    class ImageIndex
      NONE = [].freeze
      private_constant :NONE

      # The absolute number of the last line with an image.
      attr_reader :last_row

      def initialize(placements)
        @placements = placements
        @first_end = Float::INFINITY
        @last_start = @last_row = -Float::INFINITY
        placements.each { |placement| include_rows(placement.row, placement.last_row) }
        @erasable = {}
        @spared = {}
      end

      # The erasable images on an absolute line. There can be endless lines below
      # the last image, so nothing is kept for those.
      def erasable_on(line)
        return NONE if line > @last_row

        @erasable[line] ||= @placements.select do |placement|
          placement.erasable && line.between?(placement.row, placement.last_row)
        end
      end

      # Whether every image has a row between two absolute lines.
      def all_between?(first, last) = @first_end >= first && @last_start <= last

      # Remembers the last +change+ of a kind that has left all images as they were,
      # such as the rows to erase. It would do so again.
      def spare(kind, change) = @spared[kind] = change
      def spared?(kind, change) = @spared[kind] == change

      private

      def include_rows(first, last)
        @first_end = last if last < @first_end
        @last_row = last if last > @last_row
        @last_start = first if first > @last_start
      end
    end
  end
end
