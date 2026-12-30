# frozen_string_literal: true

module Obentou
  module Graphics
    # Images that a program transmitted and can show again by their id.
    class Store
      LIMIT = 320 * 1024 * 1024
      COUNT_LIMIT = 4096

      # The placements that show an image in place of text. They go with the image.
      attr_reader :virtual

      def initialize(limit: LIMIT)
        @limit = limit
        @images = {}
        @numbers = {} # The ids of all images with a number, the newest one last.
        @bytesize = 0
        @next_id = 1 << 31
        @virtual = VirtualPlacements.new
      end

      def [](id) = @images[id]

      # Numbers are chosen by the program, ids for them by the terminal.
      def find_by_number(number) = @images[@numbers[number]&.last]

      # When there is no space, images whose ids are not +shown+, and that have no
      # virtual placement, go first.
      def add(image, id: nil, number: nil, shown: [])
        id ||= free_id
        delete(id)
        image.id = id
        image.number = number
        @images[id] = image
        @bytesize += image.bytesize
        (@numbers[number] ||= []) << id if number
        make_space([*shown, *@virtual.image_ids, id]) if full?
        image
      end

      def ids_between(first, last) = @images.keys.grep(first..last)

      def delete(id)
        image = @images.delete(id) or return
        @bytesize -= image.bytesize
        @virtual.delete_all(id)
        forget_number(image.number, id) if image.number
        image
      end

      def clear
        @images.clear
        @numbers.clear
        @virtual.clear
        @bytesize = 0
      end

      private

      # A program can choose any id, also one of these.
      def free_id
        @next_id += 1
        @next_id += 1 while @images.key?(@next_id)
        @next_id
      end

      def make_space(kept)
        kept = kept.to_set
        delete(@images.each_key.find { |id| !kept.include?(id) } || @images.first.first) while @images.size > 1 && full?
      end

      def forget_number(number, id)
        ids = @numbers[number]
        ids.delete(id)
        @numbers.delete(number) if ids.empty?
      end

      def full? = @bytesize > @limit || @images.size > COUNT_LIMIT
    end
  end
end
