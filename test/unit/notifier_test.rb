# frozen_string_literal: true

require "test_helper"

class NotifierTest < Test::Unit::TestCase
  setup do
    @started = []
    @time = 100.0
  end

  def notifier(platform)
    Obentou::Notifier.new(platform:, clock: -> { @time }, spawner: ->(*command) { @started << command })
  end

  test "gives the text to a fixed script on a Mac" do
    title = "-e \"; do shell script \"id\""
    assert_true notifier(:macos).notify(title, "$(id) `id` \\n弁")
    program, *arguments = @started.first
    assert_equal "osascript", program
    assert_equal ["--", title, "$(id) `id` \\n弁"], arguments.last(3)
    script = arguments[0...-3].each_slice(2).map { |option, line| option == "-e" ? line : flunk(option) }
    assert_equal ["on run argv", "display notification (item 2 of argv) with title (item 1 of argv)", "end run"], script
  end

  data("Linux" => :linux, "BSD" => :bsd)
  test "gives the text to notify-send elsewhere" do |platform|
    assert_true notifier(platform).notify("--help <b>", "a <b>&amp; \\n -x")
    assert_equal [["notify-send", "--app-name=obentou", "--", "--help <b>", "a &lt;b&gt;&amp;amp; \\\\n -x"]], @started
  end

  test "has a title when the program gives none" do
    notifier(:linux).notify("", "done")
    assert_equal %w[obentou done], @started.first.last(2)
  end

  test "sends a title without a body" do
    notifier(:linux).notify("done", "")
    assert_equal %w[-- done], @started.first.last(2)
    assert_true notifier(:macos).notify("done", "")
    assert_equal ["done", ""], @started.last.last(2)
  end

  test "text can have any bytes" do
    assert_true notifier(:linux).notify("a\0b\xFF".b, "c\0\xFFd")
    assert_equal ["ab\uFFFD", "c\uFFFDd"], @started.first.last(2)
  end

  test "text is bounded and has no control characters" do
    notifier(:linux).notify("a\e[1m\nb", "c\td\u0085e")
    assert_equal ["a [1m b", "c d e"], @started.first.last(2)
    @time += 2
    notifier(:linux).notify("t" * 1000, "b" * 5000)
    title, body = @started.last.last(2)
    assert_equal [256, 1024], [title.length, body.length]
  end

  test "drops what comes too fast" do
    notifier = notifier(:linux)
    assert_true notifier.notify("a", "1")
    100.times { assert_false notifier.notify("a", "2") }
    @time += 0.99
    assert_false notifier.notify("a", "3")
    @time += 0.02
    assert_true notifier.notify("a", "4")
    assert_equal %w[1 4], @started.map(&:last)
  end

  data("missing" => Errno::ENOENT, "too long" => Errno::E2BIG, "not allowed" => Errno::EACCES)
  test "a program that cannot be started is ignored" do |error|
    notifier = Obentou::Notifier.new(platform: :linux, spawner: ->(*) { raise error })
    assert_false notifier.notify("a", "b")
  end

  test "starts programs without a shell and does not wait for them" do
    thread = Obentou::Notifier::SPAWN.call("sleep", "0.01; exit 3")
    assert_kind_of Thread, thread
    assert_not_equal 3, thread.value.exitstatus
    assert_raise(Errno::ENOENT) { Obentou::Notifier::SPAWN.call("obentou no such program") }
  end
end
