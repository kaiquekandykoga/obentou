# frozen_string_literal: true

module Obentou
  module Input
    # A list above the bar, of which the user picks an entry. What is written in
    # the bar leaves only the entries that match it.
    class ListDialog < TextDialog
      # So many entries are visible, if there is room for them.
      ROWS = 10

      # The block gets the +value+ of the one that was chosen.
      Entry = Data.define(:text, :note, :value) do
        def initialize(text:, value:, note: nil) = super
      end

      # The action that opens this list, or nil. When it is chosen again, the list closes.
      attr_reader :action

      def initialize(terminal, entries, title:, action: nil, &choose)
        super()
        @terminal = terminal
        @entries = entries
        @texts = entries.map { |entry| PlainText.line(entry.text) }
        @fuzzy = Fuzzy.new(@texts)
        @title = PlainText.line(title)
        @action = action
        @choose = choose
        show_matches
      end

      def again = close

      def key(press, repeated: false)
        case press.key
        when :up then go(-1)
        when :down then go(1)
        when :page_up then turn_page(-1)
        when :page_down then turn_page(1)
        when "p" then go(-1) if control?(press)
        when "n" then go(1) if control?(press)
        when :return then choose unless repeated
        end
        super
      end

      # Chooses another entry, but does not go around at the ends.
      def move(distance)
        @chosen = (@chosen + distance).clamp(0, [@matches.size - 1, 0].max)
      end

      # The visible entries as in Gpu::View.
      def list
        scroll
        @matches[@top, rows].map.with_index(@top) do |index, place|
          [@texts[index], @entries[index].note, place == @chosen ? :chosen : :item]
        end
      end

      private

      def label = @title
      def status = @matches.empty? ? "no match" : "#{@matches.size} of #{@entries.size}"

      # The bar needs a row too.
      def rows = [ROWS, @terminal.rows - 1].min

      def change(query)
        super
        show_matches
      end

      def show_matches
        @matches = @fuzzy.search(@query)
        @chosen = @top = 0
      end

      # The first one comes after the last one.
      def go(step)
        @chosen = (@chosen + step) % @matches.size if @matches.any?
      end

      def turn_page(direction) = move(direction * [rows, 1].max)

      # The chosen entry is always visible, and no row stays empty that could show one.
      def scroll
        @top = @top.clamp(@chosen - rows + 1, @chosen) if rows.positive?
        @top = @top.clamp(0, [@matches.size - rows, 0].max)
      end

      # The block can open another dialog.
      def choose
        index = @matches[@chosen] or return
        close
        @choose.call(@entries[index].value)
      end
    end
  end
end
