# frozen_string_literal: true

require "test_helper"

class VirtualPlacementTest < Test::Unit::TestCase
  include TerminalHelpers

  Placeholder = Obentou::Graphics::Placeholder
  CELL = Placeholder::CHARACTER

  setup do
    @terminal = build_terminal(cols: 10, rows: 4, history_limit: 100)
    @terminal.set_cell_size(10, 20)
  end

  def kitty(control, payload = "")
    @terminal.feed("\e_G#{control};#{[payload].pack("m0")}\e\\")
  end

  def transmit(id, width: 40, height: 40, action: "t", keys: "")
    kitty("a=#{action},f=24,s=#{width},v=#{height},i=#{id},q=2#{keys}", "abc" * width * height)
  end

  # Text for a cell with these numbers.
  def cell(*numbers) = CELL + numbers.map { |number| Placeholder::DIACRITICS[number] }.pack("U*")

  def show(id: 1, cols: 4, rows: 2) = @terminal.feed(Placeholder.rows(id:, cols:, rows:).join("\r\n"))

  def shown = @terminal.shown_placements
  def places = shown.map { |placement| placement.to_a.values_at(1, 2, 3, 4) }
  def sources = shown.map(&:source)

  # -- Creating ------------------------------------------------------------

  data("show" => "p", "transmit and show" => "T")
  test "is created without drawing anything" do |action|
    transmit(1)
    @terminal.feed("ab")
    kitty("a=#{action},f=24,s=1,v=1,i=1,p=3,U=1,c=4,r=2", "abc")
    assert_equal "\e_Gi=1,p=3;OK\e\\", @replies
    assert_equal [2, 0], cursor(@terminal)
    assert_empty @terminal.screen.placements
    assert_empty shown
  end

  test "shows the image where its text is" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed("\r\n  ")
    @terminal.feed("#{Placeholder.rows(id: 1, cols: 4, rows: 2).join("\r\n  ")}x")
    placement = shown.first
    assert_equal [[1, 2, 4, 2]], places
    assert_equal [[0, 0, 40, 40]], sources
    assert_equal [4.0, 2.0, 0, 0, -1, 0],
                 [placement.width, placement.height, placement.inset_x, placement.inset_y, placement.z, placement.id]
    assert_same @terminal.images[1], placement.image
    assert_false placement.erasable
  end

  test "costs nothing without a virtual placement" do
    show
    placements = [Object.new]
    @terminal.screen.define_singleton_method(:visible_placements) { placements }
    @terminal.screen.define_singleton_method(:visible_lines) { raise "not needed" }
    assert_same placements, shown
  end

  test "comes after the other images" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    show
    transmit(2, action: "T", keys: ",C=1")
    assert_equal([2, 1], shown.map { |placement| placement.image.id })
  end

  test "has the size of the image without another one" do
    transmit(1, width: 21, height: 41, action: "T", keys: ",U=1")
    show(cols: 5, rows: 4)
    assert_equal [[0, 0, 3, 3]], places
    @terminal.set_cell_size(5, 10)
    assert_equal [[0, 0, 3, 3]], places
  end

  test "computes only the missing side" do
    transmit(1, width: 40, height: 40, action: "T", keys: ",U=1,c=8")
    show(cols: 8, rows: 4)
    assert_equal [[0, 2, 4, 2]], places
  end

  test "a new one replaces the one with the same ids" do
    transmit(1)
    kitty("a=p,U=1,i=1,p=5,c=4,r=2,q=2")
    kitty("a=p,U=1,i=1,p=5,c=2,r=1,q=2")
    show
    assert_equal [[0, 0, 2, 1]], places
  end

  test "a placement id has only one placement, virtual or not" do
    transmit(1)
    kitty("a=p,i=1,p=5,C=1,q=2")
    kitty("a=p,U=1,i=1,p=5,c=4,r=2,q=2")
    assert_empty @terminal.screen.placements
    kitty("a=p,i=1,p=5,C=1,q=2")
    show
    assert_equal @terminal.screen.placements, shown
  end

  test "shows a part of the image" do
    transmit(1)
    kitty("a=p,U=1,i=1,x=10,y=20,w=20,h=20,c=2,r=1,q=2")
    show(cols: 2, rows: 1)
    assert_equal [[10, 20, 20, 20]], sources
  end

  test "a part outside of the image shows nothing and replaces the one before" do
    transmit(1)
    kitty("a=p,U=1,i=1,c=4,r=2,q=2")
    kitty("a=p,U=1,i=1,x=40,c=4,r=2")
    show
    assert_equal "\e_Gi=1;OK\e\\", @replies
    assert_empty shown
  end

  test "works with a number, whose id needs the third diacritic" do
    kitty("a=T,f=24,s=10,v=20,I=7,U=1", "abc" * 200)
    id = @replies[/i=(\d+)/, 1].to_i
    low = [16, 8, 0].map { |shift| (id >> shift) & 0xFF }.join(";")
    @terminal.feed("\e[38;2;#{low}m#{cell(0, 0, id >> 24)}")
    assert_equal [[0, 0, 1, 1]], places
  end

  test "refuses a relative one" do
    transmit(1)
    kitty("a=p,U=1,i=1,P=1")
    assert_match(/EINVAL/, @replies)
  end

  test "does nothing for an image without an id" do
    kitty("a=T,f=24,s=1,v=1,U=1", "abc")
    assert_equal [0, 0], cursor(@terminal)
    assert_empty @terminal.screen.placements
    assert_empty @replies
  end

  # -- Proportions ---------------------------------------------------------

  test "is centered between empty columns" do
    transmit(1, width: 10, height: 20, action: "T", keys: ",U=1,c=4,r=1")
    show(rows: 1)
    assert_equal [[0, 1, 2, 1]], places
    assert_equal [0.5, 5, 1.0], [shown[0].inset_x, shown[0].offset_x, shown[0].width]
    assert_equal [[0, 0, 10, 20]], sources
  end

  test "is centered between empty rows" do
    transmit(1, width: 40, height: 20, action: "T", keys: ",U=1,c=4,r=4")
    show(rows: 4)
    assert_equal [[1, 0, 4, 2]], places
    assert_equal [0.5, 10, 1.0], [shown[0].inset_y, shown[0].offset_y, shown[0].height]
  end

  test "a cell beside the image shows nothing" do
    transmit(1, width: 10, height: 20, action: "T", keys: ",U=1,c=5,r=1")
    @terminal.feed("\e[38;5;1m#{cell(0, 0)} #{cell(0, 2)} #{cell(0, 5)} #{cell(9, 2)}")
    assert_equal [[0, 2, 1, 1]], places
  end

  test "a part of the text shows the same part of the image" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed("\e[38;5;1mab#{cell(1, 1)}#{cell(1, 2)}")
    assert_equal [[0, 2, 2, 1]], places
    assert_equal [[10, 20, 20, 20]], sources
  end

  # -- Reading the text ----------------------------------------------------

  RUNS = {
    "nothing given" => [[[], [], []], [[0, 0, 3]]],
    "only the row of the first" => [[[1], [], []], [[1, 0, 3]]],
    "only rows" => [[[1], [1], [1]], [[1, 0, 3]]],
    "another row" => [[[0], [1]], [[0, 0, 1], [1, 0, 1]]],
    "a gap in the columns" => [[[1, 0], [1, 2], []], [[1, 0, 1], [1, 2, 2]]],
    "the same column again" => [[[0, 1], [0, 1]], [[0, 1, 1], [0, 1, 1]]],
    "a first column" => [[[1, 2], [], [0, 0]], [[1, 2, 2], [0, 0, 1]]]
  }.freeze

  data(RUNS)
  test "takes missing numbers from the cell to the left" do |(cells, expected)|
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed("\e[38;5;1m#{cells.map { |numbers| cell(*numbers) }.join}")
    runs = shown.map { |placement| [placement.source[1].to_i / 20, placement.source[0].to_i / 10, placement.cols] }
    assert_equal expected, runs
  end

  test "text between the cells ends what they have in common" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed("\e[38;5;1m#{cell(1, 1)}x#{CELL}")
    assert_equal [[10, 20, 10, 20], [0, 0, 10, 20]], sources
  end

  data("foreground" => "\e[38;5;2m", "underline" => "\e[58;5;1m")
  test "takes nothing from a cell of another color" do |color|
    transmit(1)
    transmit(2)
    [1, 2].each { |id| kitty("a=p,U=1,i=#{id},p=1,c=4,r=2,q=2") }
    @terminal.feed("\e[38;5;1m#{cell(1, 1)}#{color}#{CELL}")
    assert_equal [[10, 20, 10, 20], [0, 0, 10, 20]], sources
  end

  test "takes the highest byte only from the cell before the column" do
    [1, 1 | (2 << 24)].each { |id| transmit(id, action: "T", keys: ",U=1,c=4,r=2") }
    @terminal.feed("\e[38;5;1m#{cell(0, 0, 2)}#{cell(0, 1)}#{cell(0, 3)}")
    assert_equal([[1 | (2 << 24), 2], [1, 1]], shown.map { |placement| [placement.image.id, placement.cols] })
  end

  data("16 colors" => [9, "91"], "256 colors" => [200, "38;5;200"], "direct" => [0x010203, "38;2;1;2;3"])
  test "reads the id from the color" do |(id, color)|
    transmit(id, action: "T", keys: ",U=1,c=1,r=1")
    @terminal.feed("\e[#{color}m#{CELL}")
    assert_equal([id], shown.map { |placement| placement.image.id })
  end

  test "reads the placement id from the color of the underline" do
    transmit(1)
    kitty("a=p,U=1,i=1,p=300,c=2,r=1,q=2")
    kitty("a=p,U=1,i=1,p=7,c=4,r=2,q=2")
    @terminal.feed("\e[38;5;1;58;5;7m#{cell(0, 0)} \e[58;2;0;1;44m#{cell(0, 0)} \e[58;5;9m#{cell(0, 0)}")
    assert_equal [7, 300], shown.map(&:id)
    @terminal.feed("\e[2J\e[H\e[59m#{cell(0, 0)} \e[58;5;0m#{cell(0, 0)}")
    assert_equal 2, shown.size
  end

  test "an unknown id or no color shows nothing" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed("#{cell(0, 0)}\e[38;5;2m#{cell(0, 0)}\e[38;5;1m#{cell(0, 0, 296)}")
    assert_empty shown
  end

  test "joins no rows that show other columns or do not follow each other" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed("\e[38;5;1m#{cell(0, 0)}\r\n#{cell(1, 1)}\r\n#{cell(1, 1)}")
    assert_equal [[0, 0, 1, 1], [1, 0, 1, 1], [2, 0, 1, 1]], places
  end

  test "follows the text into the history" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    show
    @terminal.feed("\r\n" * 4)
    assert_empty shown
    @terminal.screen.scroll_viewport(1)
    assert_equal [[1, 0, 4, 1]], places
    @terminal.screen.scroll_viewport(1)
    assert_equal [[0, 0, 4, 2]], places
  end

  test "goes with its text" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    show
    @terminal.feed("\e[2J")
    assert_empty shown
  end

  test "both screens show it" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed("\e[?1049h\e[H")
    show
    assert_equal 1, shown.size
  end

  # -- Deleting ------------------------------------------------------------

  def stored? = !@terminal.images[1].nil?

  def prepare_deletion
    kitty("a=t,f=24,s=1,v=1,I=5,q=2", "abc")
    @number_id = @terminal.images.find_by_number(5).id
    transmit(1)
    [1, @number_id].each { |id| kitty("a=p,U=1,i=#{id},p=2,c=4,r=2,q=2") }
    @terminal.feed("\e[H")
    show
  end

  data(%w[a c p,x=1,y=1 q,x=1,y=1 x,x=1 y,y=1 z,z=-1 i,i=2 i,i=1,p=3 n,I=6 r,x=2,y=9].to_h { |keys| [keys, keys] })
  test "is not deleted by" do |keys|
    [keys, keys.sub(/./, &:upcase)].each do |target|
      prepare_deletion
      kitty("a=d,d=#{target}")
      assert_equal [1, true], [shown.size, stored?], target
    end
  end

  data(%w[i,i=1 i,i=1,p=2 r,x=1,y=3].to_h { |keys| [keys, keys] })
  test "is deleted by" do |keys|
    { keys => true, keys.sub(/./, &:upcase) => false }.each do |target, stored|
      prepare_deletion
      kitty("a=d,d=#{target}")
      assert_equal [0, stored], [shown.size, stored?], target
    end
  end

  data("n" => true, "N" => false)
  test "is deleted by its number" do |stored|
    prepare_deletion
    kitty("a=d,d=#{stored ? "n" : "N"},I=5,p=2")
    assert_false @terminal.images.virtual.used?(@number_id)
    assert_equal stored, !@terminal.images[@number_id].nil?
  end

  test "keeps the data when another placement still uses it" do
    transmit(1)
    [2, 3].each { |id| kitty("a=p,U=1,i=1,p=#{id},c=4,r=2,q=2") }
    kitty("a=d,d=I,i=1,p=2")
    show
    assert_equal [[3], true], [shown.map(&:id), stored?]
  end

  test "keeps the data when the last visible placement goes" do
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    kitty("a=p,i=1,C=1,q=2")
    kitty("a=d,d=A")
    show
    assert_equal [1, true], [shown.size, stored?]
  end

  data("new image" => "\e_Ga=t,f=24,s=1,v=1,i=1,q=2;YWJj\e\\", "damaged image" => "\e_Ga=t,i=1,q=2;YWJj\e\\",
       "reset" => "\ec")
  test "goes with its image" do |sequence|
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed(sequence)
    show
    assert_empty shown
    assert_true @terminal.images.virtual.empty?
  end

  test "the store keeps its image as long as it can" do
    store = Obentou::Graphics::Store.new(limit: 10)
    images = Array.new(3) { Obentou::Graphics::Image.new(width: 1, height: 1, channels: 4, pixels: "1234") }
    store.add(images[0], id: 1)
    store.virtual.add(images[0], 0, cols: 1, rows: 1, source: [0, 0, 1, 1])
    store.add(images[1], id: 2)
    store.add(images[2], id: 3)
    assert_equal [1, 3], store.ids_between(1, 3)
    store.delete(1)
    assert_true store.virtual.empty?
  end

  # -- Hostile input -------------------------------------------------------

  test "limits the size in cells" do
    transmit(1, width: 1, height: 1, action: "T", keys: ",U=1,c=99999999999,r=99999999999")
    virtual = @terminal.images.virtual.find(1, 0)
    assert_equal [1000, 1000], [virtual.cols, virtual.rows]
    show
    assert_empty shown
  end

  test "limits the number, and drops the oldest" do
    transmit(1)
    transmit(2)
    kitty("a=p,U=1,i=2,q=2")
    1100.times { |id| kitty("a=p,U=1,i=1,p=#{id + 1},c=1,r=1,q=2") }
    virtual = @terminal.images.virtual
    assert_equal [1024, false], [virtual.size, virtual.used?(2)]
    assert_nil virtual.find(1, 76)
    assert_not_nil virtual.find(1, 77)
  end

  test "limits what is shown" do
    @terminal = build_terminal(cols: 200, rows: 20)
    @terminal.set_cell_size(10, 20)
    transmit(1, action: "T", keys: ",U=1,c=4,r=2")
    @terminal.feed("\e[38;5;1m#{cell(0, 0) * 4000}")
    assert_equal 1024, shown.size
  end

  test "never raises" do
    ["c=-1,r=-5", "c=0,r=0", "x=-1,w=-1", "c=x,r=y", "p=-4", "z=99999999999999999999"].each do |keys|
      transmit(1, action: "T", keys: ",U=1,#{keys}")
      show
      assert_nothing_raised { shown }
    end
    kitty("a=p,U=1,i=9")
    assert_match(/ENOENT/, @replies)
  end
end
