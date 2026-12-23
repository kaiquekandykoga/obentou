# frozen_string_literal: true

require "test_helper"

class CommandMarksTest < Test::Unit::TestCase
  setup do
    @time = 0
    @terminal = Obentou::Terminal.new(cols: 30, rows: 6, history_limit: 100, clock: -> { @time })
    @marks = Obentou::Input::CommandMarks
  end

  def command(input, status, seconds, output: "")
    @terminal.feed("\e]133;A\a$ \e]133;B\a#{input}\r\n\e]133;C\a#{output}")
    @time += seconds
    @terminal.feed("\e]133;D#{";#{status}" if status}\a")
  end

  def marks = @marks.marks(@terminal.screen)
  def notes = @marks.notes(@terminal.screen)

  test "marks what worked and what did not" do
    command("true", 0, 0)
    command("false", 1, 0)
    command("unknown", nil, 0)
    @terminal.feed("\e]133;A\a$ \e]133;B\a\e]133;D\a\e]133;A\a$ \e]133;B\asleep\r\n\e]133;C\a")
    assert_equal [[0, :succeeded], [1, :failed]], marks
    assert_equal [[1, 24, "exit 1", :note]], notes
  end

  data(0.99 => nil, 1 => "1.0s", 3.24 => "3.2s", 59.96 => "1m 0s", 72.9 => "1m 12s", 3600 => "1h 0m",
       7380 => "2h 3m")
  test "tells how long a command took" do |text|
    command("x", 0, data_label)
    assert_equal text ? [[0, 30 - text.length, text, :note]] : [], notes
  end

  test "a note has both, and only a place that is free" do
    command("false", 127, 2)
    assert_equal [[0, 16, "exit 127  2.0s", :note]], notes
    command("x" * 13, 127, 2)
    assert_equal [2], [notes.size]
    command("x" * 14, 127, 2)
    assert_equal [2], [notes.size]
    @terminal.feed("\e[1;30Hx")
    assert_equal [1], [notes.size]
  end

  test "looks only at what is visible" do
    100.times { |number| command("x", number % 2, 0) }
    looked = 0
    @terminal.screen.commands.each do |command|
      command.define_singleton_method(:finish) { super().tap { looked += 1 } }
    end
    assert_equal 5, marks.size
    @terminal.screen.scroll_viewport(3)
    assert_equal [0, 1, 2, 3, 4, 5], marks.map(&:first)
    assert_operator looked, :<, 40
  end
end
