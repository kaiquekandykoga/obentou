# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "tmpdir"

class SavedStateTest < Test::Unit::TestCase
  SavedState = Obentou::SavedState
  GEOMETRY = Obentou::Window::Geometry.new(x: -5, y: 40, width: 800, height: 500, fullscreen: true)
  SETTINGS = SavedState::Settings.new(font_size: 13.5, columns: 100, rows: 30)
  STATE = SavedState::State.new(geometry: GEOMETRY, font_size: 18, settings: SETTINGS, directory: "/弁当",
                                history: "\e[31ma\e[0m\r\n", screen: "👩‍🍳 b",
                                tmux: SavedState::Attached.new(socket: %w[-L lunch], session: "弁 当"))

  setup do
    @root = Dir.mktmpdir
    @path = File.join(@root, "state", "obentou", "session.json")
    @saved = SavedState.new(@path)
  end

  teardown { FileUtils.remove_entry(@root) }

  test "gives back what was written, once" do
    assert_nil @saved.take
    @saved.write(STATE)
    assert_equal STATE, SavedState.new(@path).take
    assert_nil @saved.take
    assert_empty files
  end

  test "only the user can read it" do
    before = File.umask(0)
    @saved.write(STATE)
    assert_equal [0o600, 0o700], [mode(@path), mode(File.dirname(@path))]
    File.chmod(0o755, File.dirname(@path))
    File.chmod(0o644, @path)
    @saved.write(STATE)
    assert_equal [0o600, 0o700], [mode(@path), mode(File.dirname(@path))]
  ensure
    File.umask(before)
  end

  # The file must not be open to others for a moment either.
  test "is private before it has any text" do
    before = File.umask(0)
    modes = []
    @saved.define_singleton_method(:publish) do |temporary|
      modes << (File.stat(temporary).mode & 0o777)
      super(temporary)
    end
    @saved.write(STATE)
    assert_equal [0o600], modes
  ensure
    File.umask(before)
  end

  test "replaces what an earlier window has written" do
    @saved.write(STATE)
    @saved.write(STATE.with(screen: "later"))
    assert_equal ["session.json"], files
    assert_equal "later", @saved.take.screen
  end

  test "reports that it cannot write, and leaves nothing behind" do
    FileUtils.mkdir_p(@path) # A directory in the place of the file.
    assert_match(/\Aobentou: cannot save .*\n\z/, errors_of { @saved.write(STATE) })
    assert_equal ["session.json"], files
    FileUtils.rm_r(File.join(@root, "state"))
    File.write(File.join(@root, "state"), "")
    assert_match(/\Aobentou: cannot save .*\n\z/, errors_of { @saved.write(STATE) })
  end

  test "a broken error output does not matter" do
    FileUtils.mkdir_p(@path)
    original = $stderr
    $stderr = StringIO.new.tap { |errors| errors.define_singleton_method(:write) { |*| raise Errno::EPIPE } }
    assert_nothing_raised { @saved.write(STATE) }
  ensure
    $stderr = original
  end

  test "deletes the file" do
    assert_nothing_raised { @saved.delete }
    @saved.write(STATE)
    @saved.delete
    assert_empty files
  end

  # -- Damaged files -----------------------------------------------------

  data("nothing" => "", "no JSON" => "lunch", "half a file" => '{"version":1,"screen":"a', "a list" => "[1]",
       "a number" => "1", "null" => "null", "no version" => "{}", "another version" => '{"version":2,"screen":"a"}',
       "invalid bytes" => "\xFF\xFE", "deep" => "#{"[" * 5000}#{"]" * 5000}")
  test "ignores and removes a file that it does not understand" do |text|
    write_file(text)
    assert_nil @saved.take
    assert_empty files
  end

  test "ignores and removes a file that is too large" do
    write_file("")
    File.truncate(@path, SavedState::SIZE_LIMIT + 1)
    assert_nil @saved.take
    assert_empty files
  end

  test "does not wait for something that is no file" do
    FileUtils.mkdir_p(@path)
    assert_nil @saved.take
    assert_nothing_raised { @saved.delete }
    Dir.rmdir(@path)
    File.mkfifo(@path)
    assert_nil @saved.take
  end

  data(
    "geometry" => [:geometry, nil, [nil, 1, "a", [], {}, { x: 1 }, { **GEOMETRY.to_h, x: 1.5 },
                                    { **GEOMETRY.to_h, y: nil }, { **GEOMETRY.to_h, fullscreen: 1 }]],
    "font size" => [:font_size, nil, [nil, "14", 3, 201, [], true]],
    "settings" => [:settings, nil,
                   [nil, 1, [], {}, { **SETTINGS.to_h, font_size: "a" }, { **SETTINGS.to_h, rows: 1.5 }]],
    "directory" => [:directory, nil, [nil, 1, "", "lunch", "~", "/a\0b", []]],
    "tmux" => [:tmux, nil,
               [nil, 1, [], {},
                *[nil, "", 1, [], "a\nb", "a\e", "a" * 201].map { |name| { socket: %w[-L a], session: name } },
                *[nil, "-L", [], %w[-L], %w[-f a], ["-L", ""], ["-L", 1], ["-S", "a"], ["-S", "/a\0"], ["-L", "a\r"],
                  %w[-L a b], ["-S", "/#{"a" * 1024}"]].map { |socket| { socket:, session: "a" } }]],
    "history" => [:history, "", [nil, 1, [], {}]],
    "screen" => [:screen, "", [nil, 1, [], {}]]
  )
  test "drops only the part that is damaged" do |(name, empty, values)|
    @saved.write(STATE)
    document = JSON.parse(File.read(@path, encoding: Encoding::UTF_8))
    values.each do |value|
      write_file(JSON.generate({ **document, name.to_s => value }))
      assert_equal STATE.with(name => empty), @saved.take, value.inspect
    end
  end

  test "understands a file without a session of tmux" do
    @saved.write(STATE)
    write_file(JSON.generate(JSON.parse(File.read(@path)).except("tmux")))
    assert_equal STATE.with(tmux: nil), @saved.take
  end

  test "does not write a session that it would not read" do
    @saved.write(STATE.with(tmux: SavedState::Attached.new(socket: %w[-L a], session: "a" * 201)))
    assert_equal STATE.with(tmux: nil), @saved.take
  end

  # -- What is written ---------------------------------------------------

  test "keeps the end of a text that is too long" do
    line = "#{"弁" * 100}\r\n"
    @saved.write(STATE.with(history: "first\r\n#{line * ((SavedState::TEXT_LIMIT / line.bytesize) + 9)}last\r\n"))
    history = @saved.take.history
    assert_operator history.bytesize, :<=, SavedState::TEXT_LIMIT
    assert_true history.start_with?(line)
    assert_true history.end_with?("\r\nlast\r\n")
  end

  test "text of any kind does not make the file too large" do
    @saved.write(STATE.with(history: "\e\r\n" * (SavedState::TEXT_LIMIT / 3), screen: "\e" * SavedState::TEXT_LIMIT))
    assert_operator File.size(@path), :<=, SavedState::SIZE_LIMIT
    assert_not_nil @saved.take
  end

  test "drops a directory that JSON cannot have" do
    @saved.write(STATE.with(directory: "/caf\xE9"))
    assert_equal STATE.with(directory: nil), @saved.take
    @saved.write(STATE.with(directory: "/弁".b))
    assert_equal "/弁", @saved.take.directory
  end

  test "sizes of a font can be any numbers" do
    @saved.write(STATE.with(font_size: 27/2r))
    assert_equal 13.5, @saved.take.font_size
  end

  test "knows the settings of a configuration" do
    config = Obentou::Config.new
    config.font nil, size: 27/2r
    config.window columns: 100, rows: 30
    assert_equal SETTINGS, SavedState::Settings.of(config)
  end

  # -- Place -------------------------------------------------------------

  data("a directory" => ["/state", "/state"], "nothing" => [nil, "/home/me/.local/state"],
       "an empty one" => ["", "/home/me/.local/state"], "a relative one" => ["state", "/home/me/.local/state"])
  test "is where the system keeps states" do |(state_home, expected)|
    with_environment("XDG_STATE_HOME" => state_home, "HOME" => "/home/me") do
      assert_equal "#{expected}/obentou/session.json", SavedState.default_path
    end
  end

  test "works without a home" do
    with_environment("XDG_STATE_HOME" => nil, "HOME" => "relative") do
      saved = SavedState.new
      assert_nil saved.take
      assert_nothing_raised { saved.delete }
      assert_match(/\Aobentou: cannot save .*home.*\n\z/, errors_of { saved.write(STATE) })
    end
  end

  private

  def files = Dir.exist?(File.dirname(@path)) ? Dir.children(File.dirname(@path)) : []
  def mode(path) = File.stat(path).mode & 0o777

  def write_file(text)
    FileUtils.mkdir_p(File.dirname(@path))
    File.binwrite(@path, text)
  end

  def errors_of
    original = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = original
  end

  def with_environment(variables)
    before = variables.to_h { |name, _| [name, ENV.fetch(name, nil)] }
    ENV.update(variables)
    yield
  ensure
    ENV.update(before)
  end
end
