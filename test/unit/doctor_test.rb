# frozen_string_literal: true

require "test_helper"
require "stringio"

class DoctorTest < Test::Unit::TestCase
  # Without the libraries of the system and a window.
  class FakeDoctor < Obentou::Doctor
    attr_accessor :works

    private

    def check(*) = works
    def check_graphics = true
  end

  # Stands in for Obentou::Tmux.
  FakeTmux = Struct.new(:the_server, :usual_server) do
    def server(_environment) = the_server
    def default_server(_environment) = usual_server
    def pane(_environment) = "%7"
  end

  FakeServer = Struct.new(:questions) do
    def run(*arguments)
      questions << arguments
      { "display-message" => "3.2\n", "show-options" => "off\n" }[arguments.first]
    end
  end

  data("works" => [true, 0], "fails" => [false, 1])
  test "tmux does not change the result when the terminal" do |(works, status)|
    [FakeTmux.new, FakeTmux.new(FakeServer.new([]))].each do |tmux|
      assert_equal status, run_doctor(tmux, works:)
    end
  end

  test "tells about tmux" do
    run_doctor(FakeTmux.new)
    assert_match(/^  optional  tmux        not found$/, @output.string)
    run_doctor(FakeTmux.new(nil, FakeServer.new([])))
    assert_match(/^  check     tmux        allow-passthrough off; .*: set -gq allow-passthrough on$/, @output.string)
  end

  test "asks for the settings of its own pane, if it is in one" do
    inside = FakeServer.new([])
    run_doctor(FakeTmux.new(inside, nil))
    assert_include inside.questions, ["show-options", "-pAv", "-t", "%7", "allow-passthrough"]
    outside = FakeServer.new([])
    run_doctor(FakeTmux.new(nil, outside))
    assert_include outside.questions, ["show-options", "-gwv", "allow-passthrough"]
  end

  private

  def run_doctor(tmux, works: true)
    @output = StringIO.new
    doctor = FakeDoctor.new(@output, environment: {}, tmux:)
    doctor.works = works
    doctor.run
  end
end
