# frozen_string_literal: true

module Obentou
  module Graphics
    # Images that a program transmitted and can show again by their id.
    class Store
      LIMIT = 320 * 1024 * 1024

      def initialize(limit: LIMIT)
        @limit = limit
        @images = {}
        @numbers = {}
        @next_id = 1 << 31
      end

      def [](id) = @images[id]

      # Numbers are chosen by the program, ids for them by the terminal.
      def find_by_number(number) = @images[@numbers[number]]

      def add(image, id: nil, number: nil)
        id ||= @next_id += 1
        image.id = id
        @images.delete(id)
        @images[id] = image
        @numbers[number] = id if number
        @images.delete(@images.first.first) while @images.size > 1 && bytesize > @limit
        image
      end

      def delete(id)
        @numbers.delete_if { |_number, known| known == id }
        @images.delete(id)
      end

      def clear
        @images.clear
        @numbers.clear
      end

      private

      def bytesize = @images.each_value.sum(&:bytesize)
    end
  end
end
