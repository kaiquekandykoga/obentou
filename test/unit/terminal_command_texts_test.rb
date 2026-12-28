# frozen_string_literal: true

require "test_helper"

# What the user typed and what commands wrote, read from the screen.
class TerminalCommandTextsTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build }

  def build(cols: 10, rows: 6, **) = build_terminal(cols:, rows:, **)
  def feed(text) = @terminal.feed(text)
  def screen = @terminal.screen
  def commands = screen.commands
  def prompt = "\e]133;A\a$ \e]133;B\a"
  def shell(name, output = "out\r\n") = "#{prompt}#{name}\r\n\e]133;C\a#{output}\e]133;D;0\a"
  def text_of(command) = @terminal.text_of(command)
  def written_by(command) = @terminal.output_of(command)
  def texts(command) = [text_of(command), written_by(command)]

  test "reads the texts of the primary screen while the alternate one is shown" do
    feed("#{shell("a")}#{prompt}vi\r\n\e]133;C\aout\r\n\e[?1049h\e[Hother text\r\n")
    assert_equal([%w[a out], %w[vi out]], @terminal.commands.map { |command| texts(command) })
  end

  test "reads what was typed and written" do
    feed("#{prompt}echo  0123456789\r\n> x  \\\r\n\r\n> y\r\n")
    feed("\e]133;C\aa  b\r\n\r\n0123456789弁e\u0301👨‍👩‍👧\r\n\e]133;D\a")
    assert_equal ["echo  0123456789 > x  \\ > y", "a  b\n\n0123456789弁e\u0301👨‍👩‍👧"], texts(commands[0])
    texts(commands[0]).each { |text| assert_equal [Encoding::UTF_8, true], [text.encoding, text.valid_encoding?] }
  end

  test "white space with a line break in it becomes one space" do
    feed("#{prompt} a \u00A0\r\n \u00A0b\u00A0 c \r\n\e]133;C\a")
    assert_equal "a b\u00A0 c", text_of(commands[0])
  end

  test "control characters are never in what was typed and written" do
    feed("#{prompt}a\x01\x7F\u0085b\tc\r\n\e]133;C\ad\x02\x7F\u0084e\v\tf\u2028\r\n\e]133;D\a")
    texts(commands[0]).each { |text| assert_no_match(/[\p{Cc}&&[^\n]]/, text) }
  end

  # -- Several lines --------------------------------------------------------

  def lines_of(command) = @terminal.text_of(command, lines: true)

  test "what was typed has its line breaks when they are asked for" do
    ps2 = "\e]133;A;k=s\a> \e]133;B\a"
    feed("#{prompt}for i in 1 2\r\n#{ps2}do echo   $i\r\n#{ps2}done\r\n\e]133;C\a1\r\n2\r\n")
    assert_equal ["for i in 1 2\ndo echo   $i\ndone", "for i in 1 2 do echo   $i done"],
                 [lines_of(commands[0]), text_of(commands[0])]
    [4, 25, 3, 10].each do |cols|
      @terminal.resize(cols, 6)
      assert_equal "for i in 1 2\ndo echo   $i\ndone", lines_of(commands[0])
    end
  end

  test "one line stays one, also when it wraps" do
    feed("#{prompt}echo  012弁弁弁弁弁56789 \r\n\e]133;C\a")
    assert_equal ["echo  012弁弁弁弁弁56789"] * 2, [lines_of(commands[0]), text_of(commands[0])]
  end

  test "lines keep their indentation and empty lines, but no blanks at their ends" do
    feed("#{prompt} \r\n  a  \r\n\r\n  b\\ \r\n   \r\n\e]133;C\a")
    assert_equal "a\n\n  b\\", lines_of(commands[0])
  end

  test "what was typed in lines has no other control characters" do
    feed(prompt)
    screen.write([97, 0x85, 0x0B, 98], Obentou::Style::DEFAULT)
    feed("\r\nc\r\n\e]133;C\a")
    assert_equal ["a b\nc", "a b c"], [lines_of(commands[0]), text_of(commands[0])]
  end

  test "an empty text in lines is UTF-8 too" do
    feed("#{prompt}\r\n\e]133;C\a")
    assert_equal ["", Encoding::UTF_8], [lines_of(commands[0]), lines_of(commands[0]).encoding]
  end

  test "there are no lines when there is no text" do
    feed("#{prompt}ls")
    assert_nil lines_of(@terminal.last_command)
    feed("\r\n\e]133;C\a\e]133;D\a\e[H\e[2J")
    assert_nil lines_of(@terminal.last_command)
  end

  test "what was typed is not known without its mark" do
    feed("\e]133;A\a$ ls\r\n\e]133;C\aout\r\n\e]133;D\a")
    assert_equal [nil, "out"], texts(commands[0])
  end

  test "a command that has not begun has no texts" do
    feed("#{prompt}ls")
    assert_equal [nil, nil], texts(@terminal.last_command)
  end

  test "an empty output is an empty text" do
    feed("#{prompt}true\r\n\e]133;C\a")
    assert_equal ["true", ""], texts(commands[0])
    feed("\e]133;D;0\a#{prompt}")
    assert_equal ["true", ""], texts(commands[0])
  end

  test "reads the output up to the cursor while the command runs" do
    feed("#{prompt}x\r\n\e]133;C\aone\r\ntw")
    assert_equal "one\ntw", written_by(commands[0])
    feed("o\r\n")
    assert_equal "one\ntwo", written_by(commands[0])
  end

  test "reads what is left of an output" do
    @terminal = build(history_limit: 2)
    feed("#{prompt}x\r\n\e]133;C\a#{(1..9).map { |n| "#{n}\r\n" }.join}")
    command = @terminal.last_command
    assert_equal [nil, "3\n4\n5\n6\n7\n8\n9"], texts(command)
    feed("\e]133;D\a")
    assert_equal [nil, "3\n4\n5\n6\n7\n8\n9"], texts(command)
    feed("y\r\n" * 6)
    assert_equal "9", written_by(command)
    feed("y\r\n")
    assert_equal [nil, nil], texts(command)
    feed("y\r\n")
    assert_equal [nil, nil], texts(command)
  end

  test "an empty output that has left the history is gone" do
    @terminal = build(history_limit: 0)
    feed("#{prompt}x\r\n\e]133;C\a\e]133;D\a#{"\n" * 9}")
    assert_nil written_by(@terminal.last_command)
  end

  test "what was typed is gone with its first line" do
    @terminal = build(history_limit: 1)
    feed("\e]133;A\adir\r\n$ \e]133;B\aa\r\n> b\r\n\e]133;C\a\r\n\r\n\r\n")
    assert_equal "a > b", text_of(@terminal.last_command)
    feed("\r\n")
    assert_empty commands
    assert_equal "a > b", text_of(@terminal.last_command)
    feed("\r\n")
    assert_nil text_of(@terminal.last_command)
  end

  test "reads the same texts after lines are rewrapped" do
    feed((1..4).map { |n| shell("#{n}23456789 x", "#{n}123456789ab\r\nc\r\n") }.join)
    [4, 25, 3, 7, 10].each do |cols|
      @terminal.resize(cols, 6)
      expected = (1..4).map { |n| ["#{n}23456789 x", "#{n}123456789ab\nc"] }
      assert_equal(expected, @terminal.commands.map { |command| texts(command) })
    end
  end

  test "finds the texts of commands whose prompts come into one row" do
    feed((1..5).map { |n| "#{prompt}#{n}\e]133;C\aout12345\e]133;D\a" }.join)
    @terminal.resize(60, 6)
    assert_equal([0], commands.map { |command| command.prompt[0] }.uniq)
    assert_equal((1..5).map { |n| [n.to_s, "out12345"] }, commands.map { |command| texts(command) })
  end

  # -- Positions in a blank part of a row -----------------------------------

  def move_right(column) = "\e[1;#{column + 1}H"
  def output_column = screen.last_command.output[1] - screen.position[0]

  # Input, column of the output, widths of the window.
  data("a blank last column" => ["x", 49, [40]],
       "text up to the edge" => ["x" * 38, 49, [40]],
       "text that wraps up to the edge" => ["x" * 38, 49, [20]],
       "text that wraps" => ["x" * 38, 49, [30]],
       "the output at the edge" => ["x", 40, [40]],
       "the text and the output at the edge" => ["x" * 38, 40, [40]],
       "a wide character at the edge" => ["#{"x" * 36}弁", 49, [40]],
       "one column" => ["x", 49, [1]],
       "several widths" => ["x", 49, [40, 60, 20, 50, 7]],
       "a pending wrap" => ["x" * 58, 60, [60, 30, 50]])
  test "an output that begins after blanks is whole in a narrower window, with" do |(typed, column, widths)|
    @terminal = build(cols: 60, rows: 50, history_limit: 100)
    feed("#{prompt}#{typed}#{move_right(column) if column < 60}\e]133;C\a")
    assert_equal "", written_by(commands[0])
    widths.each do |cols|
      @terminal.resize(cols, 50)
      assert_equal [0, ""], [output_column, written_by(commands[0])], cols.to_s
    end
    feed("hello\r\nworld\r\n\e]133;D;0\a")
    [widths.last, 60, 25, 60].each do |cols|
      @terminal.resize(cols, 50)
      assert_equal "hello\nworld", written_by(commands[0]), cols.to_s
    end
  end

  test "a finished command after blanks keeps its texts in a narrower window" do
    @terminal = build(cols: 60)
    feed("#{prompt}ls#{move_right(45)}\e]133;C\a#{move_right(50)}\e]133;D;0\a\r\n#{shell("b")}")
    [40, 4, 60, 30].each do |cols|
      @terminal.resize(cols, 6)
      assert_equal [["ls", ""], %w[b out]], commands.map { |command| texts(command) }, cols.to_s
    end
  end

  test "a prompt after blanks stays before its input in a narrower window" do
    @terminal = build(cols: 60)
    feed("#{move_right(48)}\e]133;A\a#{move_right(50)}\e]133;B\a")
    @terminal.resize(40, 6)
    feed("ls\r\n\e]133;C\aout\r\n\e]133;D\a")
    assert_equal %w[ls out], texts(commands[0])
  end

  test "a prompt at the right leaves the texts whole in a narrower window" do
    right = "\e7#{move_right(55)}\e]133;A;k=r\a[r]\e]133;B\a\e8"
    @terminal = build(cols: 60)
    feed("#{prompt}#{right}ls#{move_right(59)}\e]133;C\a")
    [40, 57, 30].each { |cols| @terminal.resize(cols, 6) }
    feed("hello\r\nworld\r\n\e]133;D;0\a")
    assert_equal "hello\nworld", written_by(commands[0])
  end

  # The cursor cannot wait for a wrap there, so it stays on the last character.
  data("on the text" => 40, "after blanks" => 49)
  test "an output is whole in a narrower window without automatic wrapping, with the cursor" do |column|
    @terminal = build(cols: 60)
    feed("\e[?7l#{prompt}#{"x" * 38}#{move_right(column)}\e]133;C\a")
    @terminal.resize(40, 6)
    assert_equal [0, ""], [output_column, written_by(commands[0])]
    feed("h\r\nworld\r\n")
    assert_equal "h\nworld", written_by(commands[0])
  end

  data("on another row" => ["\r\n", ""], "after them" => ["\e[1;55H", ""], "before them" => ["\e[1;1H", nil])
  test "positions after blanks keep their order in a narrower window, with the cursor" do |(move, output)|
    @terminal = build(cols: 60)
    feed("#{move_right(38)}\e]133;A\a#{move_right(40)}\e]133;B\a#{move_right(45)}\e]133;C\a#{move}")
    @terminal.resize(40, 6)
    command = screen.last_command
    positions = [command.prompt, command.input, command.output]
    assert_equal positions.sort, positions
    assert_operator command.output[1], :<=, 40
    assert_equal ["", output], texts(command)
  end

  # -- Texts that are gone --------------------------------------------------

  data("a prompt that replaces it" => "\e[H\e]133;A\a\e]133;B\aother\r\n\e]133;C\aother\r\n",
       "a full reset" => "\ecother\r\nother\r\n",
       "a full reset and other commands" => "\ec\e]133;A\a\e]133;B\aother\r\n\e]133;C\aother\r\n",
       "clearing the screen" => "\e[H\e[2J\e[3J\e]133;A\a\e]133;B\aother\r\n\e]133;C\aother\r\n",
       "its prompt leaving the history" => "\e]133;A\a\e]133;B\aother\r\n\e]133;C\a#{"other\r\n" * 9}")
  test "a command has no texts after" do |input|
    @terminal = build(history_limit: 2)
    feed(shell("a"))
    command = @terminal.last_command
    assert_equal %w[a out], texts(command)
    feed(input)
    assert_equal [nil, nil], texts(command)
    assert_false @terminal.commands.include?(command)
  end

  test "a command has no texts after what is above the cursor was cleared" do
    feed("#{shell("a")}#{prompt}b\r\n\e]133;C\aout\r\n")
    old, running = commands
    screen.clear_above_cursor
    assert_equal [[nil, nil]] * 2, [texts(old), texts(running)]
    feed("more\r\n")
    assert_equal [[nil, nil], [nil, "more"]], [texts(old), texts(running)]
  end

  test "half of what was typed is not shown after the rest was cleared" do
    feed("#{prompt}a\r\n> b")
    screen.clear_above_cursor
    feed("\r\n\e]133;C\aout\r\n")
    assert_equal [nil, "out"], texts(@terminal.last_command)
  end

  test "half of what was typed is not shown after its first row was deleted" do
    feed("\e]133;A\adir\r\n$ \e]133;B\aa\r\n> b\r\n\e]133;C\aout\r\n\e]133;D\a\e[2;1H\e[M")
    assert_equal [nil, "out"], texts(commands[0])
  end

  test "an output is gone when all its rows were deleted" do
    feed("#{shell("a", "1\r\n2\r\n")}\e[2;1H\e[M")
    assert_equal %w[a 2], texts(commands[0])
    feed("\e[M")
    assert_equal ["a", nil], texts(commands[0])
  end

  test "a command below a smaller screen does not get the text that comes there" do
    feed("\r\n\r\n#{shell("a")}\e[H")
    @terminal.resize(10, 2)
    @terminal.resize(10, 6)
    feed("other\r\n" * 6)
    assert_equal [nil, nil], texts(@terminal.last_command)
  end

  test "a command whose cursor is before its output has no output" do
    feed("#{prompt}clear\r\n\e]133;C\a\e[H\e[2J")
    assert_nil written_by(@terminal.last_command)
  end
end
