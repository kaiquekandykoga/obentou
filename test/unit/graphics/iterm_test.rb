# frozen_string_literal: true

require "test_helper"

class ItermTest < Test::Unit::TestCase
  include TerminalHelpers

  setup do
    @terminal = build_terminal(cols: 20, rows: 10)
    @terminal.set_cell_size(10, 20)
  end

  def png(width, height) = Obentou::Graphics::Png.encode(width, height, "\0" * (width * height * 4))
  def command(text) = @terminal.feed("\e]1337;#{text}\a")
  def send_parts(data) = [data].pack("m0").scan(/.{1,30}/) { |part| command("FilePart=#{part}") }
  def cells = @terminal.screen.placements.map { |placement| [placement.cols, placement.rows] }

  data("no movement" => ["1", [2, 1]], "movement" => ["0", [6, 2]])
  test "a program can keep the cursor where it is" do |(value, position)|
    @terminal.feed("\e[2;3H")
    command("File=inline=1;doNotMoveCursor=#{value}:#{[png(40, 40)].pack("m0")}")
    assert_equal [[4, 2]], cells
    assert_equal position, cursor(@terminal)
  end

  # The imgcat of iTerm2 sends all images like this.
  test "shows a file that is sent in parts" do
    command("MultipartFile=inline=1;width=3;name=YQ==")
    send_parts(png(40, 40))
    assert_empty cells
    command("FileEnd")
    assert_equal [[3, 2]], cells
    command("FileEnd")
    assert_equal 1, cells.size
    assert_true @terminal.screen.placements.first.erasable
  end

  test "a new file in parts drops the unfinished one" do
    command("MultipartFile=inline=1")
    command("FilePart=AAAA")
    command("MultipartFile=inline=1")
    send_parts(png(10, 20))
    command("FileEnd")
    assert_equal [[1, 1]], cells
  end

  test "ignores downloads, and parts without a file" do
    send_parts(png(10, 20))
    command("FileEnd")
    command("MultipartFile=name=YQ==")
    send_parts(png(10, 20))
    command("FileEnd")
    assert_empty cells
  end

  test "a reset ends a file in parts" do
    command("MultipartFile=inline=1")
    send_parts(png(10, 20))
    @terminal.feed("\ec")
    command("FileEnd")
    assert_empty cells
  end

  test "limits the size of all parts together" do
    file = png(10, 20)
    part = "FilePart=#{"A" * (52 * 1024 * 1024)}"
    # The parser would take seconds for this much text.
    @terminal.osc("1337;MultipartFile=inline=1")
    @terminal.osc("1337;FilePart=#{[file].pack("m0")}")
    5.times { @terminal.osc("1337;#{part}") }
    @terminal.osc("1337;FileEnd")
    assert_empty cells
  end
end
