# frozen_string_literal: true

module Obentou
  module Graphics
    # Images that a program transmitted and can show again by their id.
    class Store
      LIMIT = 320 * 1024 * 1024
      COUNT_LIMIT = 4096

      def initialize(limit: LIMIT)
        @limit = limit
        @images = {}
        @numbers = {} # The ids of all images with a number, the newest one last.
        @bytesize = 0
        @next_id = 1 << 31
      end

      def [](id) = @images[id]

      # Numbers are chosen by the program, ids for them by the terminal.
      def find_by_number(number) = @images[@numbers[number]&.last]

      def add(image, id: nil, number: nil)
        id ||= @next_id += 1
        delete(id)
        image.id = id
        image.number = number
        @images[id] = image
        @bytesize += image.bytesize
        (@numbers[number] ||= []) << id if number
        delete(@images.first.first) while @images.size > 1 && full?
        image
      end

      def delete(id)
        image = @images.delete(id) or return
        @bytesize -= image.bytesize
        forget_number(image.number, id) if image.number
        image
      end

      def clear
        @images.clear
        @numbers.clear
        @bytesize = 0
      end

      private

      def forget_number(number, id)
        ids = @numbers[number]
        ids.delete(id)
        @numbers.delete(number) if ids.empty?
      end

      def full? = @bytesize > @limit || @images.size > COUNT_LIMIT
    end
  end
end
