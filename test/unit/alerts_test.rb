# frozen_string_literal: true

require "test_helper"

class AlertsTest < Test::Unit::TestCase
  FakeApp = Struct.new(:config, :terminal, :focused) do
    alias_method :focused?, :focused
  end

  setup do
    @time = 0
    @shown = []
    terminal = Obentou::Terminal.new(cols: 40, rows: 5, clock: -> { @time })
    @app = FakeApp.new(Obentou::Config.new, terminal, false)
    @alerts = Obentou::Alerts.new(@app, notifier: self)
    terminal.on_event { |name, *arguments| @alerts.command_finished(*arguments) if name == :command_finished }
  end

  # Stands in for the notifier.
  def notify(title, body) = @shown << [title, body]

  def run_command(input, seconds, status = 0)
    @app.terminal.feed("\e]133;A\a$ \e]133;B\a#{input}\r\n\e]133;C\aout\r\n")
    @time += seconds
    @app.terminal.feed("\e]133;D#{";#{status}" if status}\a")
    @shown.tap { @shown = [] }
  end

  data(unfocused: [true, false], always: [true, true], never: [false, false])
  test "shows what programs say when the user wants it" do |(away, here)|
    @app.config.notifications(when: data_label)
    [[false, away], [true, here]].each do |focused, expected|
      @app.focused = focused
      @alerts.program("a", "b")
      assert_equal expected ? [%w[a b]] : [], @shown
      @shown.clear
    end
  end

  test "tells the end of a long command" do
    assert_equal [["make all", "finished in 1m 12s"]], run_command("make all", 72)
    assert_equal [["make", "failed with status 2 after 10.0s"]], run_command("make", 10, 2)
    assert_empty run_command("make", 9.9)
    @app.config.notifications(after: 5)
    assert_equal [["make", "finished in 9.9s"]], run_command("make", 9.9)
    @app.config.notifications(after: nil)
    assert_empty run_command("make", 1000)
    @app.config.notifications
    @app.focused = true
    assert_empty run_command("make", 1000)
  end

  test "no command is long enough when the user wants to hear of none" do
    [nil, false].each do |never|
      @app.config.notifications(after: never)
      assert_empty run_command("make", 1000), never.inspect
    end
  end

  test "the text of a command is one short line" do
    assert_equal ["echo a b", "finished in 20.0s"], run_command("echo a\r\n  b", 20).first
    title, = run_command("x" * 150, 20).first
    assert_equal "#{"x" * 79}…", title
    assert_equal ["A command", "finished in 20.0s"], run_command("", 20).first
  end

  # Half of a command would mislead.
  test "a command whose beginning was deleted has no text" do
    @app.terminal.feed("\e]133;A\a$ \e]133;B\arm -r /tmp/x \r\n  /tmp/y\r\n\e]133;C\a\e[H\e[M")
    @time += 20
    @app.terminal.feed("\e]133;D;0\a")
    assert_equal [["A command", "finished in 20.0s"]], @shown
  end

  # Reading it takes long, and the terminal waits meanwhile.
  test "does not read an input of very many rows" do
    @app.terminal.define_singleton_method(:text_of) { |_| raise "read" }
    assert_equal ["A command", "finished in 20.0s"], run_command("x\r\n" * 501, 20).first
  end

  test "tells the end of a command in a pane of tmux" do
    ["make%20all", ""].each do |text|
      @app.terminal.feed("\e[?1049h\e]8133;C;%1;#{text};/\a")
      @time += 120
      @app.terminal.feed("\e]8133;D;%1;0\a")
    end
    assert_equal [["make all", "finished in 2m 0s"], ["A command", "finished in 2m 0s"]], @shown
  end
end
