# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "pathname"
require "tempfile"
require "tmpdir"

class ConfigTest < Test::Unit::TestCase
  def load_config(source)
    Tempfile.create(["config", ".rb"]) do |file|
      file.write(source)
      file.close
      return Obentou::Config.load(file.path)
    end
  end

  test "has useful defaults" do
    config = Obentou::Config.new
    assert_equal 14, config.font_size
    assert_equal 10_000, config.history_limit
    assert_kind_of Obentou::Theme, config.color_theme
    assert_not_nil config.bindings[Obentou::Input::KeyPress.parse("shift+pageup")]
  end

  test "uses the light theme by default" do
    assert_equal Obentou::Theme.fetch(:light), Obentou::Config.new.color_theme
  end

  test "selects the dark theme by name" do
    config = Obentou::Config.new
    config.theme :obentou
    assert_equal Obentou::Theme.fetch(:obentou), config.color_theme
  end

  test "reads every setting" do
    config = load_config(<<~RUBY)
      Obentou.configure do |config|
        config.font "Fira Code", size: 16, line_height: 1.2, ligatures: false
        config.theme :gruvbox
        config.colors background: "#101112", red: "#ff0000", bright_blue: 0x0000ff
        config.window columns: 100, rows: 30, padding: 4
        config.cursor :bar, blink: false
        config.scrollback 500
        config.shell "/bin/sh", "-i"
        config.env "EDITOR" => "vi"
        config.performance max_fps: 60, vsync: true
        config.option_as_alt true
        config.copy_on_select true
      end
    RUBY
    assert_equal ["Fira Code", 16, 1.2, false],
                 [config.font_family, config.font_size, config.line_height, config.ligatures]
    assert_equal [0x101112, 0xff0000, 0x0000ff],
                 [config.color_theme.background, config.color_theme.ansi[1], config.color_theme.ansi[12]]
    assert_equal Obentou::Theme.fetch(:gruvbox).foreground, config.color_theme.foreground
    assert_equal [100, 30, 4], [config.columns, config.rows, config.padding]
    assert_equal [:bar, false], [config.cursor_shape, config.cursor_blink]
    assert_equal 500, config.history_limit
    assert_equal ["/bin/sh", "-i"], config.command
    assert_equal({ "EDITOR" => "vi" }, config.environment)
    assert_equal [60, true], [config.max_fps, config.vsync]
    assert_equal [true, true], [config.alt_sends_escape, config.copies_on_select]
  end

  test "binds keys to actions and blocks" do
    config = Obentou::Config.new
    block = proc { :ran }
    config.bind("ctrl+shift+x", &block)
    config.bind("ctrl+shift+y", :paste)
    config.unbind("shift+pageup")
    assert_same block, config.binding_for(Obentou::Input::KeyPress.parse("ctrl+shift+x"))
    assert_equal :paste, config.binding_for(Obentou::Input::KeyPress.parse("ctrl+shift+y"))
    assert_nil config.binding_for(Obentou::Input::KeyPress.parse("shift+pageup"))
  end

  test "an action can be a string, or anything that can be called" do
    config = Obentou::Config.new
    config.bind("ctrl+shift+x", "copy")
    config.bind("ctrl+shift+y", method(:puts))
    assert_equal :copy, config.binding_for(Obentou::Input::KeyPress.parse("ctrl+shift+x"))
    assert_equal method(:puts), config.binding_for(Obentou::Input::KeyPress.parse("ctrl+shift+y"))
  end

  test "turns the environment and the command into strings" do
    config = Obentou::Config.new
    config.env EDITOR: "vim", "N" => 1
    config.env "EDITOR" => :vi, PAGER: nil
    assert_equal({ "EDITOR" => "vi", "N" => "1", "PAGER" => nil }, config.environment)
    config.shell Pathname("/bin/zsh"), :"-c", 5
    assert_equal ["/bin/zsh", "-c", "5"], config.command
    config.shell [Pathname("/bin/zsh"), "-zsh"], "-i"
    assert_equal [["/bin/zsh", "-zsh"], "-i"], config.command
  end

  data("nothing" => [], "nil" => [nil])
  test "a shell without a program is the login shell" do |command|
    config = Obentou::Config.new
    config.shell "/bin/cat"
    config.shell(*command)
    assert_nil config.command
  end

  test "events and cursors can be strings" do
    config = Obentou::Config.new
    config.on("title") { nil }
    config.cursor "bar"
    assert_equal [:title], config.hooks.keys
    assert_equal :bar, config.cursor_shape
  end

  test "registers hooks and timers" do
    config = Obentou::Config.new
    config.on(:title) { |_, title| title }
    config.every(5) { nil }
    assert_equal 1, config.hooks[:title].size
    assert_equal [5], config.timers.map(&:first)
  end

  data(
    "unknown theme" => "config.theme :nope", "bad color" => 'config.colors background: "nope"',
    "unknown color" => 'config.colors purpleish: "#fff"', "unknown hook" => "config.on(:nope) { }",
    "unknown action" => 'config.bind "f1", :explode', "bad key" => 'config.bind("ctrl+nope") { }',
    "bad size" => 'config.font "x", size: "big"', "bad cursor" => "config.cursor :triangle",
    "negative timer" => "config.every(0) { }", "typo" => "config.fnot 1",
    "unknown action as text" => 'config.bind "f1", "explode"', "no action" => 'config.bind "f1", 5',
    "endless timer" => "config.every(Float::INFINITY) { }", "no timer" => "config.every(Float::NAN) { }",
    "hook without a block" => "config.on :title", "timer without a block" => "config.every 5"
  )
  test "explains mistakes and where they are" do |line|
    error = assert_raise(Obentou::Config::Invalid) { load_config("Obentou.configure do |config|\n  #{line}\nend\n") }
    assert_match(/config.*\.rb:2/, error.message)
  end

  test "reports syntax errors" do
    assert_raise(Obentou::Config::Invalid) { load_config("Obentou.configure do |") }
  end

  test "reports a file that is missing" do
    error = assert_raise(Obentou::Config::Invalid) { Obentou::Config.load("/nope.rb") }
    assert_match(%r{\A/nope\.rb: }, error.message)
  end

  # Ruby has a file with this name too.
  test "a relative name is a file of the current directory" do
    Dir.mktmpdir do |directory|
      Dir.chdir(directory) do
        File.write("English.rb", "Obentou.configure do |config|\n  config.scrollback 7\nend\n")
        assert_equal 7, Obentou::Config.load("English.rb").history_limit
        File.write("English.rb", "\nraise 'oops'\n")
        error = assert_raise(Obentou::Config::Invalid) { Obentou::Config.load("English.rb") }
        assert_equal "English.rb:2: oops", error.message
      end
    end
  end

  data("empty" => "", "relative" => "settings", "missing" => nil)
  test "ignores a directory for the configuration that is not absolute" do |value|
    with_home do |home|
      path = write_config(File.join(home, ".config"))
      write_config(File.join(home, "settings"))
      ENV["XDG_CONFIG_HOME"] = value
      Dir.chdir(home) { assert_equal path, Obentou::Config.default_path }
    end
  end

  test "finds the configuration in the directory of the environment" do
    with_home do |home|
      write_config(File.join(home, ".config"))
      path = write_config(ENV["XDG_CONFIG_HOME"] = File.join(home, "settings"))
      assert_equal path, Obentou::Config.default_path
    end
  end

  test "a missing default file is not an error" do
    assert_kind_of Obentou::Config, Obentou::Config.load(nil)
  end

  private

  def with_home
    before = ENV.to_h.slice("HOME", "XDG_CONFIG_HOME")
    Dir.mktmpdir do |home|
      ENV["HOME"] = home
      yield home
    end
  ensure
    %w[HOME XDG_CONFIG_HOME].each { |name| ENV[name] = before[name] }
  end

  def write_config(directory)
    File.join(directory, "obentou", "config.rb").tap do |path|
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "")
    end
  end
end
