# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"

class WindowTest < Test::Unit::TestCase
  LIMIT = 15

  # SDL calls the resize block while it holds a lock of its own. If another
  # thread waits for that lock with Ruby's global lock in hand, both stop
  # forever. A stopped process cannot time out, so this one is a child.
  STRESS = <<~'RUBY'
    require "obentou"
    begin
      window = Obentou::Window.new(width: 100, height: 100, title: "test", hidden: true)
    rescue Obentou::Error => e
      puts "no display: #{e.message}"
      exit
    end
    resized = 0
    window.on_resize { resized += 1 }
    sender = Thread.new { 20_000.times { window.wake_up } }
    turn = 0
    while sender.alive?
      window.wait_events(1)
      window.resize(100 + ((turn += 1) % 50), 100) if (turn % 10).zero?
    end
    window.close
    puts "finished, resized: #{resized.positive?}"
  RUBY

  test "waking up from another thread never blocks" do
    output, status = run_child(STRESS)
    omit(output) if output.start_with?("no display") && !ENV["OBENTOU_REQUIRE_DISPLAY"]
    assert_not_nil status, "the window froze"
    assert_equal "finished, resized: true", output.strip
  end

  private

  # Returns the output and the status, which is nil when the child had to be killed.
  def run_child(source)
    library = File.expand_path("../../lib", __dir__)
    Open3.popen2e(RbConfig.ruby, "-I", library, "-e", source) do |input, output, process|
      input.close
      finished = process.join(LIMIT)
      Process.kill(:KILL, process.pid) unless finished
      [output.read, finished && process.value]
    end
  end
end
