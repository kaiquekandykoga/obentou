# frozen_string_literal: true

require "test_helper"

class CommandTest < Test::Unit::TestCase
  def command(**values)
    Obentou::Command.new([0, 0]).tap { |command| values.each { |name, value| command.public_send(:"#{name}=", value) } }
  end

  test "is at the prompt until its output begins" do
    assert_false command.at_prompt?
    assert_true command(input: [0, 2]).at_prompt?
    assert_false command(input: [0, 2], output: [1, 0]).at_prompt?
    assert_false command(input: [0, 2], finish: [1, 0]).at_prompt?
  end

  test "runs until it finishes" do
    assert_false command.running?
    assert_true command(output: [1, 0]).running?
    assert_false command(output: [1, 0], finish: [2, 0]).running?
  end

  test "fails with a status that is not zero" do
    assert_false command(exit_status: 1).failed?
    assert_false command(finish: [1, 0]).failed?
    assert_false command(finish: [1, 0], exit_status: 0).failed?
    assert_true command(finish: [1, 0], exit_status: 1).failed?
  end

  test "has a duration once it has finished" do
    assert_nil command(started_at: 1.0).duration
    assert_nil command(finished_at: 1.0).duration
    assert_equal 2.5, command(started_at: 1.0, finished_at: 3.5).duration
  end

  test "remembers that the beginning of its texts was deleted" do
    cut = command(input: [1, 2], output: [3, 0])
    cut.cut(4..)
    assert_equal [false, false], [cut.input_cut?, cut.output_cut?]
    cut.cut(1..1)
    cut.cut(2...3)
    assert_equal [true, false], [cut.input_cut?, cut.output_cut?]
    cut.cut(3..3)
    assert_equal [true, true], [cut.input_cut?, cut.output_cut?]
  end

  test "has nothing to cut before its texts begin" do
    new = command
    new.cut(0..)
    assert_equal [false, false], [new.input_cut?, new.output_cut?]
  end

  test "goes on at the top of an empty screen" do
    running = command(prompt: [7, 0], input: [7, 2], output: [8, 3])
    running.restart
    assert_equal [[0, 0]] * 3, [running.prompt, running.input, running.output]
    assert_equal [true, true, true], [running.running?, running.input_cut?, running.output_cut?]
  end
end
