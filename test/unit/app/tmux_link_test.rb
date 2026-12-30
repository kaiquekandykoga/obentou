# frozen_string_literal: true

require "test_helper"

class TmuxLinkTest < Test::Unit::TestCase
  setup do
    @woken = Thread::Queue.new
    @link = Obentou::App::TmuxLink.new { @woken << true }
    @results = []
  end

  teardown { @link.close }

  def run_job(&work) = @link.run(work) { |result| @results << [result, Thread.current] }

  def finish(count = 1)
    count.times do
      assert_true @woken.pop(timeout: 5)
      @link.step
    end
  end

  test "gives the result to the block on the main thread" do
    main = Thread.current
    run_job { Thread.current == main }
    assert_empty @results
    finish
    assert_equal [[false, main]], @results
    assert_false @link.result?
  end

  test "does one job at a time, in their order" do
    running = most = 0
    3.times do |number|
      run_job do
        most = [most, running += 1].max
        sleep 0.01
        running -= 1
        number
      end
    end
    finish(3)
    assert_equal [[0, 1, 2], 1], [@results.map(&:first), most]
  end

  test "a job that fails has no result" do
    run_job { raise "oops" }
    finish
    assert_equal [nil], @results.map(&:first)
  end

  test "drops what comes while too much waits" do
    gate = Thread::Queue.new
    taken = Array.new(Obentou::App::TmuxLink::LIMIT + 1) { run_job { gate.pop } }
    assert_equal [*([true] * Obentou::App::TmuxLink::LIMIT), false], taken
  end

  test "closing ends a job that is stuck" do
    ended = false
    started = Thread::Queue.new
    run_job do
      started << true
      sleep
    ensure
      ended = true
    end
    started.pop
    @link.close
    assert_true ended
    assert_false @link.result?
  end

  test "waits for an answer, but not for long" do
    assert_equal 5, @link.ask_now(5) { 5 }
    assert_nil(@link.ask_now(5) { raise "oops" })
    time = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_nil(@link.ask_now(0.05) { sleep })
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - time, :<, 2
  end
end
