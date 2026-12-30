# frozen_string_literal: true

require "app_helpers"
require "timeout"
require "tmpdir"

# Windows that open as the last one was closed.
class AppSavedStateTest < Test::Unit::TestCase
  include AppHelpers
  include DialogHelpers

  SavedState = Obentou::SavedState

  setup do
    @root = File.realpath(Dir.mktmpdir)
    @path = File.join(@root, "obentou", "session.json")
  end

  teardown { FileUtils.remove_entry(@root) }

  test "shows the same text, and the prompt once" do
    before = after = nil
    open_shell do |terminal|
      script(terminal, [-> { prompts(terminal) == 1 }, -> { terminal.send_text("echo one; echo two\n") }],
             [-> { prompts(terminal) == 2 }, lambda {
               before = look(terminal)
               terminal.quit
             }])
    end
    assert_path_exist @path
    open_shell do |terminal|
      script(terminal, [-> { prompts(terminal) == 2 }, lambda {
        after = look(terminal)
        terminal.quit
      }])
    end
    assert_equal ["ready> echo one; echo two", "one", "two", "ready>"], before.first.first(4)
    assert_equal before, after
  end

  test "shows the scrollback again, before the shell starts" do
    before = at_start = nil
    open_shell do |terminal|
      count = "i=0; while [ $i -lt 40 ]; do i=$((i + 1)); echo line $i; done"
      script(terminal, [-> { prompts(terminal) == 1 }, -> { terminal.send_text("#{count}\n") }],
             [-> { terminal.text.match?(/line 40\s+ready>/) }, lambda {
               before = all_text
               terminal.quit
             }])
    end
    open_shell do |terminal|
      at_start = all_text
      terminal.quit
    end
    assert_operator before.size, :>, 40
    assert_equal before[0..-2], at_start
  end

  test "keeps the line of a program that still runs" do
    text = nil
    open_shell do |terminal|
      script(terminal, [-> { prompts(terminal) == 1 }, -> { terminal.send_text("cat\n") }],
             [-> { @app.instance_variable_get(:@session).busy? }, -> { terminal.quit }])
    end
    open_shell do |terminal|
      text = terminal.text
      terminal.quit
    end
    assert_equal "ready> cat", text.strip
  end

  # -- Sizes -------------------------------------------------------------

  test "has the same sizes again" do
    before = after = nil
    open_shell do |terminal|
      terminal.font_size = 20
      window.resize(*window.size.zip([90, 70]).map(&:sum))
      script(terminal, [-> { window.size.first != @app.terminal.cols }, lambda {
        @app.send(:fit_grid)
        before = sizes
        terminal.quit
      }])
    end
    open_shell do |terminal|
      after = sizes
      terminal.quit
    end
    assert_equal 20, before.first
    assert_equal before, after
  end

  data("the columns" => [{ columns: 50, rows: 10 }, 14, [20, 50, 10]],
       "the font" => [{ columns: 40, rows: 10 }, 16, [16, 40, 10]])
  test "a configuration that has changed decides about the size" do |(cells, font_size, expected)|
    at_start = text = nil
    write_state(font_size: 20, width: 900, height: 700)
    open_shell(->(config) { config.window(**cells, padding: 0) && config.font(nil, size: font_size) }) do |terminal|
      at_start = [terminal.font_size, @app.terminal.cols, @app.terminal.rows]
      text = terminal.text.strip
      terminal.quit
    end
    assert_equal expected, at_start
    assert_equal "lunch", text
  end

  test "tells the program its size at the start" do
    write_state(width: 700, height: 420)
    grid = reported = nil
    run_app("/bin/sh", "-c", "echo size $(stty size); sleep 9", saved_state:) do |config|
      config.on(:start) do |terminal|
        grid = [@app.terminal.rows, @app.terminal.cols]
        quit_when(terminal) { reported = terminal.text[/size (\d+ \d+)/, 1] }
      end
    end
    assert_not_equal [10, 40], grid
    assert_equal grid.join(" "), reported
  end

  test "input that comes while the window opens is not lost" do
    write_state
    events = [[:resize], [:text, "bento"]]
    waiting = Obentou::Window.instance_method(:wait_events)
    Obentou::Window.define_method(:wait_events) { |timeout| events.shift(2) + waiting.bind_call(self, timeout) }
    text = nil
    run_app("/bin/cat", saved_state:) do |config|
      config.on(:start) { |terminal| quit_when(terminal) { (text = terminal.text).include?("bento") } }
    end
    assert_equal %w[lunch bento], text.split
  ensure
    Obentou::Window.define_method(:wait_events, waiting)
  end

  # -- Directory ---------------------------------------------------------

  data("/" => "/", "the home" => nil)
  test "starts in the same directory when it was opened from" do |place|
    directory = make_directory("a b")
    with_home(@root) do
      Dir.chdir(place || @root) do
        assert_equal(place || @root, directory_of_shell { |terminal| terminal.send_text("cd '#{directory}'\n") })
        assert_equal directory, directory_of_shell
      end
    end
  end

  test "a shell in another directory decides itself" do
    write_state(directory: make_directory("a"))
    other = make_directory("b")
    Dir.chdir(other) { assert_equal other, directory_of_shell }
  end

  test "remembers the directory of a shell that has ended" do
    directory = make_directory("a")
    open_shell do |terminal|
      script(terminal, [-> { prompts(terminal) == 1 }, -> { terminal.send_text("cd '#{directory}'\n") }],
             [-> { @app.instance_variable_get(:@directory) == directory }, -> { terminal.send_text("exit\n") }])
    end
    assert_equal directory, saved_state.take.directory
  end

  data("is missing" => "missing", "is a file" => "file")
  test "opens in spite of a directory that" do |name|
    File.write(File.join(@root, "file"), "")
    write_state(directory: File.join(@root, name))
    text = nil
    Dir.chdir("/") do
      assert_equal("/", directory_of_shell { |terminal| text = terminal.text })
    end
    assert_not_include text, "cannot run"
  end

  test "starts the login shell there when the program of the configuration cannot run" do
    directory = make_directory("a")
    write_state(directory:)
    text = nil
    with_login_shell("/bin/sh") do
      Dir.chdir("/") do
        run_app("/nope/shell", saved_state:) do |config|
          config.window(columns: 200, rows: 10, padding: 0)
          config.env("HOME" => @root) # The startup files of the user can print anything.
          config.on(:start) do |terminal|
            terminal.send_text("echo \"<$(pwd)>\"\n")
            quit_when(terminal) { (text = terminal.text).include?("<#{directory}>") }
          end
        end
      end
    end
    assert_match(%r{\Alunch\n.*obentou: cannot run /nope/shell: }m, text)
    assert_include text, "<#{directory}>"
  end

  # -- What is not kept --------------------------------------------------

  test "neither restores nor saves when the configuration forbids it" do
    write_state
    text = nil
    open_shell(->(config) { config.restore_session(false) }) do |terminal|
      text = terminal.text
      assert_path_not_exist @path
      terminal.quit
    end
    assert_empty text.strip
    assert_path_not_exist @path
  end

  test "deletes the file at the end when the configuration has changed meanwhile" do
    open_shell do |terminal|
      write_state
      @app.config.restore_session(false)
      terminal.quit
    end
    assert_path_not_exist @path
  end

  test "opens in spite of a damaged file" do
    FileUtils.mkdir_p(File.dirname(@path))
    File.write(@path, '{"version":1,')
    text = nil
    open_shell do |terminal|
      text = terminal.text
      terminal.quit
    end
    assert_empty text.strip
    assert_not_nil saved_state.take
  end

  test "opens in spite of a text that cannot be shown" do
    write_state
    terminal_class = Obentou::Terminal
    restore = terminal_class.instance_method(:restore)
    terminal_class.define_method(:restore) { |*| raise "a bug" }
    text = nil
    open_shell do |terminal|
      quit_when(terminal) { (text = terminal.text).include?("ready>") }
    end
    assert_equal "ready>", text.strip
  ensure
    terminal_class.define_method(:restore, restore)
  end

  test "does not save after a bug of its own" do
    write_state
    assert_raise(RuntimeError) do
      open_shell { @app.define_singleton_method(:draw) { raise "a bug" } }
    end
    assert_path_not_exist @path
  end

  test "saves when the system ends it" do
    error = assert_raise(SignalException) do
      open_shell do |terminal|
        terminal.display("lunch\r\n")
        terminal.after(0) { Process.kill(:TERM, Process.pid) }
      end
    end
    assert_equal "SIGTERM", error.message
    assert_include saved_state.take.screen, "lunch"
  end

  test "keeps what a hook shows at the exit" do
    open_shell(lambda { |config|
      config.on(:exit) { |terminal| terminal.display("bye\r\n") }
    }, &:quit)
    assert_include saved_state.take.screen, "bye"
  end

  test "does nothing without a place for it" do
    with_home(@root) { run_app("/bin/sh", "-c", "echo lunch") }
    assert_not_include Dir.children(@root), ".local"
  end

  private

  def saved_state = SavedState.new(@path)

  # The block runs as soon as the window is open.
  def open_shell(configure = nil, &start)
    run_app("/bin/sh", "-i", saved_state:) do |config|
      config.env("PS1" => "ready> ", "ENV" => nil)
      configure&.call(config)
      config.on(:start, &start)
    end
  end

  def prompts(terminal) = terminal.text.scan("ready>").size

  def look(terminal)
    [terminal.text.split("\n").map(&:rstrip), [@app.terminal.screen.x, @app.terminal.screen.y]]
  end

  def all_text
    screen = @app.terminal.screen
    (screen.history + screen.lines).map { |line| line.text.rstrip }.join("\n").strip.split("\n")
  end

  def sizes = [@app.font_size, @app.terminal.cols, @app.terminal.rows, *window.size]
  def make_directory(name) = File.join(@root, name).tap { |path| Dir.mkdir(path) }

  # Where the shell is at the start. Then the block runs, and the window closes a
  # little later.
  def directory_of_shell
    directory = nil
    open_shell do |terminal|
      session = @app.instance_variable_get(:@session)
      script(terminal, [-> { prompts(terminal) >= 1 }, lambda {
        directory = session.directory
        yield terminal if block_given?
        terminal.after(0.3, &:quit)
      }])
    end
    directory
  end

  # As an earlier window with the configuration of these tests would do.
  def write_state(directory: nil, font_size: 14, width: 400, height: 300)
    geometry = Obentou::Window::Geometry.new(x: 20, y: 20, width:, height:, fullscreen: false)
    settings = SavedState::Settings.new(font_size: 14, columns: 40, rows: 10)
    saved_state.write(SavedState::State.new(geometry:, font_size:, settings:, directory:, history: "", screen: "lunch"))
  end

  def with_home(path)
    before = ENV.to_h.slice("HOME", "XDG_STATE_HOME")
    ENV.update("HOME" => path, "XDG_STATE_HOME" => nil)
    yield
  ensure
    ENV.update({ "XDG_STATE_HOME" => nil, **before })
  end
end
