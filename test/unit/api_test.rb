# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tempfile"
require "tmpdir"

class ApiTest < Test::Unit::TestCase
  # Stands in for the application, which needs a display.
  class FakeApp
    attr_reader :terminal, :sent, :calls
    attr_accessor :clipboard, :font_size, :selection

    def initialize(terminal)
      @terminal = terminal
      @sent = +""
      @calls = []
      @font_size = 14
      @clipboard = ""
    end

    def config = @config ||= Obentou::Config.new
    def send_bytes(bytes) = @sent << bytes
    def redraw = @calls << :redraw
    def quit = @calls << :quit
    def reload_config = @calls << :reload_config
    def after(seconds, &block) = @calls << [seconds, block]
    def search = @calls << :search
    def tmux_sessions = @calls << :tmux_sessions

    # A tmux in the window does it, unless there is none.
    def in_pane(action) = @tmux ? @calls << [:pane, action] : yield
    def use_tmux = @tmux = true
    def hints = @calls << :hints
    def command_palette = @calls << :command_palette
    def choose(items, title, &block) = @calls << [:choose, items, title, block]
    def notify(title, body) = @calls << [:notify, title, body]
    def show_theme(theme) = @terminal.palette.apply(config.color_theme(theme))

    # The user says yes, unless a test wants to look at the question first.
    def ask(kind, question, &answer)
      @calls << [:ask, kind, question]
      @waits ? @answer = answer : answer.call
    end

    def wait_with_answers = @waits = true
    def answer = @answer.call
  end

  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 3)
    @app = FakeApp.new(@terminal)
    @api = Obentou::Api.new(@app)
  end

  test "sends text to the program and shows text on the screen" do
    @api.send_text("ls\n")
    assert_equal "ls\n", @app.sent
    @api.display("\e[1mhi")
    assert_equal "hi", @api.text.lines.first.strip
    assert_include @app.calls, :redraw
  end

  test "pastes safely" do
    @app.clipboard = "a\nb\e[201~c"
    @api.paste
    assert_equal "a\rb[201~c", @app.sent
    @app.sent.clear
    @terminal.feed("\e[?2004h")
    @api.paste
    assert_equal "\e[200~a\rb[201~c\e[201~", @app.sent
  end

  test "pasting goes back to the end of the screen and drops the selection" do
    @terminal.feed((1..10).to_a.join("\r\n"))
    @terminal.screen.scroll_viewport(3)
    @app.selection = Obentou::Input::Selection.new(@terminal.screen, 0, 0, mode: :word)
    @api.paste("")
    assert_equal 3, @terminal.screen.scroll_offset
    assert_not_nil @app.selection
    @api.paste(@api.selection)
    assert_equal "5", @app.sent
    assert_equal 0, @terminal.screen.scroll_offset
    assert_nil @app.selection
  end

  test "sending text goes back to the end of the screen and drops the selection, like typing" do
    @terminal.feed((1..10).to_a.join("\r\n"))
    @terminal.screen.scroll_viewport(3)
    @app.selection = Obentou::Input::Selection.new(@terminal.screen, 0, 0, mode: :word)
    @api.send_text("ls\n")
    assert_equal "ls\n", @app.sent
    assert_equal 0, @terminal.screen.scroll_offset
    assert_nil @app.selection
  end

  test "text on the screen does not mix with a sequence of the program" do
    @terminal.feed("\e[3")
    @api.display("note ")
    @terminal.feed("1mX")
    assert_equal "note X", @api.text.strip
    assert_not_equal Obentou::Style::DEFAULT.fg, @terminal.screen.lines.first.styles[5].fg
  end

  data("one line" => ["ls\n", "Paste 1 line? It may run at once.  return: paste   escape: cancel"],
       "more" => ["ls\r\npwd\nw", "Paste 3 lines? They may run at once.  return: paste   escape: cancel"])
  test "asks before lines go to a program that could run them" do |(text, question)|
    @app.wait_with_answers
    @app.clipboard = text
    @api.paste
    assert_empty @app.sent
    assert_equal [:ask, :paste, question], @app.calls.last
    @app.clipboard = "rm -r /\n"
    @app.answer
    assert_equal text.gsub(/\r?\n/, "\r"), @app.sent
  end

  test "does not ask when nothing can run at once, for scripts, or when the user does not want it" do
    @app.clipboard = "ls -la\t."
    @api.paste
    @api.paste("ls\n")
    @terminal.feed("\e[?2004h")
    @app.clipboard = "ls\n"
    @api.paste
    @terminal.feed("\e[?2004l")
    @app.config.confirm_paste(false)
    @api.paste
    assert_equal "ls -la\t.ls\r\e[200~ls\r\e[201~ls\r", @app.sent
    assert_not_include @app.calls.flatten, :ask
  end

  data("nothing" => "", "control characters" => "\e\0")
  test "pastes nothing when the clipboard has no text" do |text|
    @terminal.feed("\e[?2004h")
    @api.paste(text)
    assert_empty @app.sent
  end

  test "pastes text that is not UTF-8" do
    @api.paste("caf\xE9\n\e")
    assert_equal "caf\xE9\r".b, @app.sent.b
    @app.sent.clear
    @terminal.feed("\e[?2004h")
    @api.paste("\xE9")
    assert_equal "\e[200~\xE9\e[201~".b, @app.sent.b
  end

  test "pastes no control character of the second kind" do
    ["é\u009B31m\u0080\u009F\u00A0弁", "é\u009B31m\u0080\u009F\u00A0弁".b].each do |text|
      @app.sent.clear
      @api.paste(text)
      assert_equal "é31m\u00A0弁", @app.sent
    end
    @app.sent.clear
    @api.paste("\x9B\xE9\e")
    assert_equal "\x9B\xE9".b, @app.sent.b
  end

  test "warns about an address that cannot be opened" do
    errors = capture_errors { @api.open_link("https://a.b/\0c") }
    assert_match(/cannot open .*null byte/, errors)
  end

  # The terminal that started this one can be closed.
  test "a warning that nobody can read is no error" do
    original = $stderr
    $stderr = Object.new.tap { |errors| errors.define_singleton_method(:write) { |*| raise Errno::EIO } }
    assert_nothing_raised { @api.open_link("https://a.b/\0c") }
  ensure
    $stderr = original
  end

  test "copies the selection" do
    @terminal.feed("bento")
    @app.selection = Obentou::Input::Selection.new(@terminal.screen, 0, 0).tap { |selection| selection.extend_to(2, 0) }
    @api.copy
    assert_equal "ben", @app.clipboard
    @api.copy("other")
    assert_equal "other", @app.clipboard
  end

  test "a click that selects nothing leaves the clipboard alone" do
    @terminal.feed("hello")
    @app.clipboard = "kept"
    @app.selection = Obentou::Input::Selection.new(@terminal.screen, 0, 0)
    @api.copy
    assert_equal "kept", @app.clipboard
  end

  test "a click selects nothing" do
    @terminal.feed("hello")
    assert_nil @api.selection
    @app.selection = Obentou::Input::Selection.new(@terminal.screen, 0, 0)
    assert_nil @api.selection
    @app.selection.extend_to(1, 0)
    assert_equal "he", @api.selection
  end

  test "changes the font size within limits" do
    @api.increase_font_size
    assert_equal 15, @app.font_size
    @api.font_size = 1000
    assert_equal Obentou::Api::FONT_SIZES.end, @app.font_size
    @api.reset_font_size
    assert_equal 14, @app.font_size
  end

  test "scrolls" do
    @terminal.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @api.scroll_page_up
    assert_equal 2, @terminal.screen.scroll_offset
    @api.scroll_to_top
    assert_equal 3, @terminal.screen.scroll_offset
    @api.scroll_to_bottom
    assert_equal 0, @terminal.screen.scroll_offset
  end

  data("half a line" => [0.5, 0], "more" => [1.9, 1], "all" => [Float::INFINITY, 3])
  test "scrolls whole lines" do |(lines, offset)|
    @terminal.feed("1\r\n2\r\n3\r\n4\r\n5\r\n6")
    @api.scroll(lines)
    assert_same offset, @terminal.screen.scroll_offset
    @api.scroll(-lines)
    assert_same 0, @terminal.screen.scroll_offset
  end

  test "runs a block after some seconds" do
    block = proc {}
    @api.after(0, &block)
    assert_equal [[0, block]], @app.calls
  end

  test "refuses a timer that never comes or does nothing" do
    [Float::INFINITY, -Float::INFINITY, Float::NAN].each do |seconds|
      assert_raise(ArgumentError) { @api.after(seconds) { nil } }
    end
    assert_raise(ArgumentError) { @api.after(1) }
    assert_empty @app.calls
  end

  test "changes the theme" do
    @api.theme = :gruvbox
    assert_equal Obentou::Theme.fetch(:gruvbox).background, @terminal.palette.background
  end

  test "a theme without a name is explained, and changes nothing" do
    before = @terminal.palette.background
    error = assert_raise(ArgumentError) { @api.theme = nil }
    assert_match(/\Aunknown theme: nil \(known: obentou, light/, error.message)
    assert_equal before, @terminal.palette.background
  end

  test "clears the screen and the history" do
    @terminal.feed("1\r\n2\r\n3\r\n$ x")
    @api.clear
    assert_empty @terminal.screen.history
    assert_equal "$ x", @api.text.strip
    assert_equal [3, 0], [@terminal.screen.x, @terminal.screen.y]
  end

  test "clearing drops the selection" do
    @terminal.feed("one\r\ntwo")
    @app.selection = Obentou::Input::Selection.new(@terminal.screen, 0, 0, mode: :word)
    @api.clear
    assert_nil @app.selection
  end

  test "shows an image file" do
    Tempfile.create(["picture", ".png"]) do |file|
      file.binmode
      file.write(Obentou::Graphics::Png.encode(16, 16, "\0" * 1024))
      file.close
      @api.show_image(file.path)
    end
    assert_equal 1, @terminal.screen.placements.size
  end

  # Cells are 8 pixels wide and 16 high.
  test "an image that is wider than the screen becomes smaller, as with icat" do
    show_image(320, 32)
    placement = @terminal.screen.placements.first
    assert_equal [20, 1, 20.0, 1.0], [placement.cols, placement.rows, placement.width, placement.height]
    show_image(80, 32)
    placement = @terminal.screen.placements.last
    assert_equal [10, 2], [placement.cols, placement.rows]
  end

  test "text replaces the parts of an image that it is written over" do
    show_image(80, 16)
    @terminal.feed("\rabc")
    pieces = @terminal.screen.placements.map { |placement| [placement.col, placement.cols] }
    assert_equal [[3, 7]], pieces
  end

  # A program like tmux would not draw its screen again.
  test "an image is behind a full screen program until that ends" do
    @terminal.feed("$ \e[?1049h\e[Hone\r\ntwo\r\nthree")
    show_image(80, 16)
    assert_equal ["one\ntwo\nthree", [5, 2]], [@api.text, @api.cursor]
    assert_empty @terminal.screen.placements
    @terminal.feed("\e[?1049l")
    placements = @terminal.screen.placements.map { |placement| [placement.col, placement.cols] }
    assert_equal ["$", [[2, 10]]], [@api.text.strip, placements]
  end

  test "clearing leaves the screen of a full screen program alone" do
    @terminal.feed("1\r\n2\r\n3\r\n4\e[?1049h\e[Hone\r\ntwo\r\nthree")
    @api.clear
    assert_equal "one\ntwo\nthree", @api.text
    @terminal.feed("\e[?1049l")
    assert_equal ["2\n3\n4", 1], [@api.text, @terminal.screen.history.size]
  end

  test "another theme keeps the colors that the configuration changes" do
    config = Obentou::Config.new.tap { |changed| changed.colors cursor: "#123456", red: "#654321" }
    @app.define_singleton_method(:config) { config }
    @api.theme = :gruvbox
    palette = @terminal.palette
    assert_equal [0x123456, 0x654321], [palette.cursor, palette[1]]
    assert_equal Obentou::Theme.fetch(:gruvbox).background, palette.background
  end

  data("Latin" => "ISO-8859-1", "two bytes" => "UTF-16LE", "UTF-8" => "UTF-8")
  test "text can have any encoding" do |encoding|
    text = "café".encode(encoding).freeze
    @api.send_text(text)
    @api.paste(text)
    @api.display(text)
    assert_equal "cafécafé", @app.sent
    assert_equal "café", @api.text.strip
  end

  # Other programs would load the gems of this one.
  test "the settings of Bundler do not reach the program that opens links" do
    omit("this runs without Bundler") unless defined?(Bundler) && ENV.key?("BUNDLE_GEMFILE")
    Dir.mktmpdir do |directory|
      output = File.join(directory, "output")
      program = File.join(directory, "open")
      File.write(program, <<~SH, perm: 0o700)
        #!/bin/sh
        echo "$1 <$BUNDLE_GEMFILE>" > '#{output}.new'
        mv '#{output}.new' '#{output}'
      SH
      with_opener(program) { @api.open_link("https://a.b/") }
      200.times { File.exist?(output) ? break : sleep(0.05) }
      assert_equal "https://a.b/ <>\n", File.read(output)
    end
  end

  test "a time that is no number is explained" do
    ["5", nil].each do |seconds|
      error = assert_raise(ArgumentError) { @api.after(seconds) { nil } }
      assert_equal "after needs a number of seconds, not #{seconds.inspect}", error.message
    end
  end

  test "exposes the state of the terminal" do
    @terminal.feed("\e]2;title\a\e]7;file://h/tmp\ax")
    assert_equal [20, 3, "title", "/tmp", [1, 0]], [@api.cols, @api.rows, @api.title, @api.cwd, @api.cursor]
  end

  test "shows a notification for a script" do
    @api.notify("done")
    @api.notify("done", title: "tests")
    assert_equal [[:notify, "obentou", "done"], [:notify, "tests", "done"]], @app.calls
  end

  test "every named action exists" do
    Obentou::Api::ACTIONS.each { |name| assert_true @api.respond_to?(name), name.to_s }
  end

  private

  def show_image(width, height)
    Tempfile.create(["picture", ".png"]) do |file|
      File.binwrite(file.path, Obentou::Graphics::Png.encode(width, height, "\0" * (width * height * 4)))
      @api.show_image(file.path)
    end
  end

  def with_opener(program)
    platform = Obentou::Platform
    original = platform.method(:opener)
    platform.define_singleton_method(:opener) { program }
    yield
  ensure
    platform.define_singleton_method(:opener, original)
  end

  def capture_errors
    original = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = original
  end
end

# What takes the keyboard for a script.
class ApiDialogsTest < Test::Unit::TestCase
  setup do
    @app = ApiTest::FakeApp.new(Obentou::Terminal.new(cols: 20, rows: 3))
    @api = Obentou::Api.new(@app)
  end

  test "opens the search, the hints and the palette" do
    @api.search
    @api.hints
    @api.command_palette
    assert_equal %i[search hints command_palette], @app.calls
  end

  data("an array" => [%w[a b], %w[a b]], "a range" => [1..3, [1, 2, 3]], "a hash" => [{ a: 1 }, [[:a, 1]]],
       "an enumerator" => [%w[a b].each_with_index, [["a", 0], ["b", 1]]])
  test "offers to choose from" do |(list, items)|
    block = proc {}
    @api.choose(list, title: "Letters", &block)
    @api.choose(list, &block)
    assert_equal [[:choose, items, "Letters", block], [:choose, items, "Choose", block]], @app.calls
  end

  test "opens nothing when there is nothing to choose" do
    @api.choose([]) { flunk }
    assert_empty @app.calls
  end

  data("no list" => ["text", /choose needs a list, not "text"/], "nothing" => [nil, /choose needs a list, not nil/])
  test "explains that it cannot choose from" do |(items, message)|
    error = assert_raise(ArgumentError) { @api.choose(items) { nil } }
    assert_match message, error.message
  end

  test "explains that a choice needs a block" do
    error = assert_raise(ArgumentError) { @api.choose(%w[a]) }
    assert_match(/choose needs a block/, error.message)
  end
end

# What scripts can do with the commands of a shell that marks its prompts.
class ApiCommandsTest < Test::Unit::TestCase
  setup do
    @terminal = Obentou::Terminal.new(cols: 20, rows: 3)
    @app = ApiTest::FakeApp.new(@terminal)
    @api = Obentou::Api.new(@app)
  end

  test "acts on the pane of tmux" do
    @terminal.feed("a\r\nb")
    @app.use_tmux
    %i[search clear previous_prompt next_prompt].each { |action| @api.public_send(action) }
    assert_equal [%i[pane search], %i[pane clear], %i[pane previous_prompt], %i[pane next_prompt]], @app.calls
    assert_equal "a\nb", @api.text.strip
  end

  test "knows the commands in the panes of tmux too, in their order" do
    @terminal.feed("\e]133;A\a$ \e]133;B\atmux\r\n\e]133;C\a\e[?1049h")
    @terminal.feed("\e]8133;C;%1;make%20all;/tmp\a\e]8133;C;%2;;\a\e]8133;D;%1;2\a\e[?1049l")
    @terminal.feed("\e]133;D;0\a\e]133;A\a$ \e]133;B\als\r\n\e]133;C\aout\r\n\e]133;D;0\a")
    commands = @api.commands
    assert_equal ["tmux", "make all", nil, "ls"], commands.map(&:text)
    assert_equal [nil, "%1", "%2", nil], commands.map(&:pane)
    make = commands[1]
    assert_equal [2, true, "/tmp", nil], [make.exit_status, make.failed?, make.cwd, make.output]
    assert_true commands[2].running? # As after "exec": nobody tells its end.
    assert_match(/running/, commands[2].inspect)
    assert_equal "ls", @api.last_command.text
  end

  test "goes from prompt to prompt" do
    run_commands
    screen = @terminal.screen
    tops = %i[previous_prompt previous_prompt previous_prompt next_prompt next_prompt next_prompt
              next_prompt].map do |name|
      @api.public_send(name)
      screen.viewport_top
    end
    assert_equal [4, 0, 0, 4, screen.base, screen.base, screen.base], tops
  end

  test "selects and copies the output of the last command that has ended" do
    run_commands
    @api.select_output
    assert_equal "b1\nb2 long line that wraps", @api.selection
    @api.copy_output
    assert_equal "b1\nb2 long line that wraps", @app.clipboard
    @terminal.feed("sleep\r\n\e]133;C\ax\r\n")
    @api.copy_output
    assert_equal "b1\nb2 long line that wraps", @app.clipboard
    @terminal.feed("y\e]133;D;0\a")
    @api.copy_output
    assert_equal "x\ny", @app.clipboard
  end

  test "without the output of a command, nothing changes" do
    @app.clipboard = "kept"
    %i[select_output copy_output previous_prompt next_prompt].each { |name| @api.public_send(name) }
    @terminal.feed("\e]133;A\a$ \e]133;B\atrue\r\n\e]133;C\a\e]133;D;0\a")
    %i[select_output copy_output].each { |name| @api.public_send(name) }
    assert_equal ["kept", nil], [@app.clipboard, @app.selection]
  end

  # The rows of the output are other rows on the screen of the program.
  test "leaves the clipboard and the selection alone while a full screen program runs" do
    @terminal.feed("\e]133;A\a$ \e]133;B\acmd\r\n\e]133;C\aOUTPUT\r\n\e]133;D;0\a")
    @terminal.feed("\e[?1049h\e[HALTERNATE\r\nSECRET\r\nthird")
    @app.clipboard = "kept"
    @app.selection = selected = Obentou::Input::Selection.new(@terminal.screen, 0, 0, mode: :word)
    %i[select_output copy_output].each { |name| @api.public_send(name) }
    assert_equal %w[kept ALTERNATE], [@app.clipboard, @api.selection]
    assert_same selected, @app.selection
    @terminal.feed("\e[?1049l")
    %i[select_output copy_output].each { |name| @api.public_send(name) }
    assert_equal %w[OUTPUT OUTPUT], [@app.clipboard, @api.selection]
  end

  test "knows the commands that have begun, oldest first" do
    assert_equal [[], nil], [@api.commands, @api.last_command]
    @terminal.feed("\e]7;file://h/tmp\a")
    before = Time.now
    run_commands
    assert_equal %w[a b], @api.commands.map(&:text)
    first, last = @api.commands
    assert_equal [0, false, false, "/tmp"], [first.exit_status, first.failed?, first.running?, first.cwd]
    assert_equal [1, true, false], [last.exit_status, last.failed?, last.running?]
    assert_equal "a1\na2\na3", first.output.chomp
    assert_kind_of Numeric, last.duration
    assert_true last.started_at.between?(before, Time.now)
    assert_equal @api.commands.last, @api.last_command
  end

  test "a command that runs has a duration so far, and its output so far" do
    @terminal.feed("\e]133;A\a$ \e]133;B\asleep\r\n\e]133;C\ax")
    command = @api.last_command
    first = command.duration
    sleep 0.01
    assert_operator command.duration, :>=, first + 0.01
    assert_equal [true, false, nil, "x"], [command.running?, command.failed?, command.exit_status, command.output]
    @terminal.feed("y\r\n\e]133;D;0\a")
    assert_equal [false, "xy", command.duration], [command.running?, command.output.chomp, command.duration]
  end

  test "objects for the same command are equal, and others are not" do
    run_commands
    assert_equal @api.commands, @api.commands
    assert_equal 2, (@api.commands + @api.commands).uniq.size
    assert_not_equal(*@api.commands)
    assert_not_equal @api.last_command, @terminal.commands.last
  end

  test "shows what it is without reading the screen" do
    run_commands
    @terminal.define_singleton_method(:text_of) { |_| raise "read" }
    @terminal.define_singleton_method(:output_of) { |_| raise "read" }
    assert_match(/\A#<Obentou::Api::Command exit_status=1 duration=\d+\.\d+ cwd=nil>\z/, @api.last_command.inspect)
  end

  test "copies what the history still has of a long output" do
    @terminal.history_limit = 2
    @terminal.feed("\e]133;A\a$ \e]133;B\aseq\r\n\e]133;C\a#{(1..9).to_a.join("\r\n")}\r\n\e]133;D;0\a")
    @api.copy_output
    assert_equal "6\n7\n8\n9", @app.clipboard
    @api.select_output
    assert_equal "6\n7\n8\n9", @api.selection
  end

  private

  # Three prompts, the last one without a command: at the rows 0, 4 and 8.
  def run_commands
    @terminal.feed("\e]133;A\a$ \e]133;B\aa\r\n\e]133;C\aa1\r\na2\r\na3\r\n\e]133;D;0\a")
    @terminal.feed("\e]133;A\a$ \e]133;B\ab\r\n\e]133;C\ab1\r\nb2 long line that wraps\r\n\e]133;D;1\a")
    @terminal.feed("\e]133;A\a$ \e]133;B\a")
  end
end

# The name of a file can have any character, and the shell has to read it as it is.
class ApiPathTest < Test::Unit::TestCase
  setup do
    @app = ApiTest::FakeApp.new(Obentou::Terminal.new(cols: 20, rows: 3))
    @api = Obentou::Api.new(@app)
  end

  test "pastes the path of a file for a shell" do
    @api.paste_path("/tmp/my café.txt")
    assert_equal "/tmp/my\\ caf\\é.txt ", @app.sent
  end

  test "pastes the path of a file whose name is not UTF-8" do
    path = "/tmp/it's caf\xE9 $HOME é.txt"
    [path, path.b].each do |name|
      @app.sent.clear
      @api.paste_path(name)
      assert_equal path.b, IO.popen(["/bin/sh", "-c", "printf %s #{@app.sent}".b], &:read).b
    end
  end

  data("a return" => ["/tmp/Icon\r", "$'/tmp/Icon\\015' "], "an escape" => ["a\eb", "$'a\\033b' "],
       "the second kind" => ["é\u0085b", "$'é\\302\\205b' "], "white space" => ["a\t1\nb", "$'a\\0111\\012b' "],
       "a delete and quotes" => ["it's \\ \"$HOME\"\x7F", "$'it\\'s \\\\ \"$HOME\"\\177' "],
       "the sign of the history" => ["a!b\r", "$'a\\041b\\015' "],
       "bytes that are no text too" => ["caf\xE9 é\r\u0085\x85", "$'caf\\351 é\\015\\302\\205\\205' "])
  test "pastes the path of a file with control characters as codes:" do |(path, pasted)|
    @api.paste_path(path)
    assert_equal pasted, @app.sent
    %w[bash zsh ksh].each do |shell|
      written = IO.popen([shell, "-c", "printf %s #{@app.sent}"], &:read)
      assert_equal path.b, written.b, shell
    rescue Errno::ENOENT
      next # Not every system has all of them.
    end
  end
end
