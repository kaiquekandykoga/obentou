# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "pathname"
require "tempfile"
require "tmpdir"

module ConfigHelpers
  def load_config(source)
    Tempfile.create(["config", ".rb"]) do |file|
      file.write(source)
      file.close
      return Obentou::Config.load(file.path)
    end
  end

  private

  # A configuration that requires another file.
  def with_parts
    Dir.mktmpdir do |directory|
      path = File.join(directory, "config.rb")
      File.write(path, "\n\n\nrequire_relative 'parts/keys'")
      Dir.mkdir(File.join(directory, "parts"))
      yield path, File.join(directory, "parts", "keys.rb")
    end
  end
end

class ConfigTest < Test::Unit::TestCase
  include ConfigHelpers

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
    assert_equal ["/bin/sh", "-i"], config.shell_command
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
    config.env "N" => false
    assert_equal "false", config.environment["N"]
    config.shell Pathname("/bin/zsh"), :"-c", 5
    assert_equal ["/bin/zsh", "-c", "5"], config.shell_command
    config.shell [Pathname("/bin/zsh"), "-zsh"], "-i"
    assert_equal [["/bin/zsh", "-zsh"], "-i"], config.shell_command
  end

  data("nothing" => [], "nil" => [nil])
  test "a shell without a program is the login shell" do |command|
    config = Obentou::Config.new
    config.shell "/bin/cat"
    config.shell(*command)
    assert_nil config.shell_command
  end

  test "events and cursors can be strings" do
    config = Obentou::Config.new
    config.on("title") { nil }
    config.cursor "bar"
    assert_equal [:title], config.hooks.keys
    assert_equal :bar, config.cursor_shape
  end

  test "columns, rows, padding and lines of the history are whole numbers" do
    config = Obentou::Config.new
    config.window columns: 90.0, rows: 30.0, padding: 4.0
    config.scrollback 1e3
    [[90, config.columns], [30, config.rows], [4, config.padding], [1000, config.history_limit]].each do |size, value|
      assert_same size, value
    end
    error = assert_raise(ArgumentError) { config.window columns: 90.5 }
    assert_equal "90.5 is not a whole number in 2..1000", error.message
  end

  test "the names of colors can be strings" do
    config = Obentou::Config.new
    config.colors "background" => "#101112", "bright_blue" => "#0000ff"
    assert_equal [0x101112, 0x0000ff], [config.color_theme.background, config.color_theme.ansi[12]]
  end

  test "the name of a font can be a symbol" do
    config = Obentou::Config.new
    config.font :Menlo
    assert_equal "Menlo", config.font_family
  end

  data(
    "a sign" => ["ctrl+?", "ctrl+shift+/"], "a sign with shift" => ["shift+!", "shift+1"],
    "both" => ["ctrl+alt+shift+_", "ctrl+alt+shift+-"]
  )
  test "a sign above another one is a key too" do |(chord, pressed)|
    config = Obentou::Config.new
    config.bind(chord, :copy)
    assert_equal :copy, config.binding_for(Obentou::Input::KeyPress.parse(pressed))
    config.bind(pressed, :paste)
    assert_equal :paste, config.binding_for(Obentou::Input::KeyPress.parse(pressed))
  end

  test "the locks, the keypad and the place of a key change nothing about its binding" do
    config = Obentou::Config.new
    config.bind("ctrl+5", :copy)
    config.bind("ctrl+?", :paste)
    keypad = Obentou::Input::KeyPress.from_sdl((1 << 30) | 93, 0x3040, 93)
    slash = Obentou::Input::KeyPress.from_sdl("/".ord, 0x2041, 56)
    assert_equal %i[copy paste], [config.binding_for(keypad), config.binding_for(slash)]
  end

  test "a sign needs shift, and the other modifiers of its chord" do
    config = Obentou::Config.new
    config.bind("ctrl+?", :copy)
    ["ctrl+/", "shift+/", "ctrl+alt+shift+/"].each do |chord|
      assert_nil config.binding_for(Obentou::Input::KeyPress.parse(chord)), chord
    end
    assert_equal :copy, config.binding_for(Obentou::Input::KeyPress.parse("ctrl+?"))
  end

  test "shift makes another chord of a key without a sign" do
    config = Obentou::Config.new
    %w[f1 ctrl+space ctrl+x].each { |chord| config.bind(chord, :copy) }
    %w[shift+f1 ctrl+shift+space ctrl+shift+x].each do |chord|
      assert_nil config.binding_for(Obentou::Input::KeyPress.parse(chord)), chord
    end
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
    "hook without a block" => "config.on :title", "timer without a block" => "config.every 5",
    "font without a name" => "config.font 14", "half a column" => "config.window columns: 90.5",
    "endless recursion" => "again = -> { again.call }; again.call"
  )
  test "explains mistakes and where they are" do |line|
    error = assert_raise(Obentou::Config::Invalid) { load_config("Obentou.configure do |config|\n  #{line}\nend\n") }
    assert_match(/config.*\.rb:2/, error.message)
  end

  data(
    "a list as the program" => ["config.shell %w[htop -d 10]", "the program is text, or an array of it and its name"],
    "a list among the arguments" => ['config.shell "htop", ["-d"]', "an argument of the program is text, not"],
    "a NUL byte in the command" => ['config.shell "htop\0"', "no NUL byte"],
    "a variable with an equals sign" => ['config.env "A=B" => 1', 'a variable cannot have the name "A=B"'],
    "a variable without a name" => ['config.env "" => 1', 'a variable cannot have the name ""'],
    "a NUL byte in a variable" => ['config.env "A" => "\0"', "no NUL byte"],
    "a name alone" => ['config.env "A"', 'env needs names and values, as in env("EDITOR" => "vim"), not "A"'],
    "a list of names" => ['config.env ["A"]', 'as in env("EDITOR" => "vim"), not ["A"]'],
    "a list of pairs" => ['config.env [["A", "1"]]', 'as in env("EDITOR" => "vim"), not [["A", "1"]]'],
    "no variables" => ["config.env nil", 'as in env("EDITOR" => "vim"), not nil']
  )
  test "explains what no program can be started with" do |(line, message)|
    error = assert_raise(Obentou::Config::Invalid) { load_config("Obentou.configure do |config|\n  #{line}\nend\n") }
    assert_match(/config.*\.rb:2: .*#{Regexp.escape(message)}/, error.message)
  end

  data("text" => '"5"', "nothing" => "nil")
  test "a time that is no number is explained" do |seconds|
    error = assert_raise(Obentou::Config::Invalid) { load_config("Obentou.configure { |c| c.every(#{seconds}) { } }") }
    assert_match(/rb:1: a timer needs a positive number of seconds, not #{seconds}\z/, error.message)
  end

  test "a chord can be a symbol" do
    config = Obentou::Config.new
    config.bind(:f5, :copy)
    assert_equal :copy, config.binding_for(Obentou::Input::KeyPress.parse("f5"))
    config.unbind(:f5)
    assert_nil config.binding_for(Obentou::Input::KeyPress.parse("f5"))
  end

  test "reports exceptions of every kind, but a script can end the program" do
    error = assert_raise(Obentou::Config::Invalid) { load_config("\nraise Exception, 'oops'") }
    assert_match(/config.*\.rb:2: oops/, error.message)
    assert_raise(SystemExit) { load_config("exit") }
    assert_raise(Interrupt) { load_config("raise Interrupt") }
  end

  test "remembers where the font was chosen, as only the window can look for it" do
    config = load_config("Obentou.configure do |config|\n  config.font 'A'\nend\n")
    assert_match(/config.*\.rb:2\z/, config.font_place)
    config.font "A", size: 20
    assert_match(/config.*\.rb:2\z/, config.font_place)
    assert_nil Obentou::Config.new.font_place
  end

  test "reads the other files of a configuration again" do
    with_parts do |path, part|
      File.write(part, "Obentou.configure { |config| config.scrollback 7 }")
      assert_equal 7, Obentou::Config.load(path).history_limit
      File.write(part, "Obentou.configure { |config| config.scrollback 8 }")
      assert_equal 8, Obentou::Config.load(path).history_limit
    end
  end

  test "forgets a font that does not exist, but not its size" do
    config = Obentou::Config.new
    config.font "A", size: 20, line_height: 1.5, ligatures: false
    config.forget_font
    assert_equal [nil, nil], [config.font_family, config.font_place]
    assert_equal [20, 1.5, false], [config.font_size, config.line_height, config.ligatures]
  end

  test "a mistake in another file of the configuration has the line of that file" do
    with_parts do |path, part|
      File.write(part, "\nraise 'oops'\n")
      error = assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(path) }
      assert_equal "#{File.realpath(part)}:2: oops", error.message
    end
  end

  # Everything is below the home directory when the configuration is there.
  test "a library next to the configuration is no part of it" do
    with_parts do |path, part|
      File.write(path, "$LOAD_PATH << '#{File.dirname(part)}'\nrequire 'keys'\nBentoLibrary.new.eat\n")
      File.write(part, "class BentoLibrary\n  COUNT = [0]\n  COUNT[0] += 1\n  def eat = raise(COUNT.first.to_s)\nend\n")
      2.times do
        error = assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(path) }
        assert_equal "#{path}:3: 1", error.message
      end
    ensure
      $LOAD_PATH.delete(File.dirname(part))
    end
  end

  # The names of files have the encoding of the locale.
  test "a name of a file can have any encoding" do
    Dir.mktmpdir do |directory|
      ["弁当.rb".b, (+"弁当.rb").force_encoding(Encoding::US_ASCII)].each do |name|
        path = "#{directory}/#{name}".b.force_encoding(name.encoding)
        error = assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(path) }
        assert_match(%r{/弁当\.rb: .*弁当}, error.message)
      end
    end
  end

  test "reports syntax errors" do
    assert_raise(Obentou::Config::Invalid) { load_config("Obentou.configure do |") }
  end

  test "a message can have any bytes" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "弁当.rb")
      File.write(path, 'raise "caf\xE9".b')
      error = assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(path) }
      assert_equal "#{path}:1: caf\uFFFD", error.message
    end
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

  test "knows where the configuration would be" do
    with_home do |home|
      ENV["XDG_CONFIG_HOME"] = nil
      assert_nil Obentou::Config.default_path
      assert_equal File.join(home, ".config", "obentou", "config.rb"), Obentou::Config.default_location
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

# When what has started this program is in a directory below the configuration.
class ConfigAboveProgramTest < Test::Unit::TestCase
  include ConfigHelpers

  # Ruby gives no line of the configuration for these.
  data("a syntax error" => ["x = 1\n)", /\A: .*c\.rb:2: /m],
       "a file that is missing" => [nil, /\A: cannot load such file/],
       "a directory" => [:directory, /\A: cannot load such file/])
  test "a mistake is not blamed on the program:" do |(script, message)|
    with_program do |path, start|
      script == :directory ? Dir.mkdir(path) : (File.write(path, script) if script)
      error = assert_raise(Obentou::Config::Invalid) { load(start) }
      assert_match message, error.message.delete_prefix(path)
      assert_empty(Obentou::Config.files.grep(/start/))
    end
  end

  test "a mistake in a required file is found" do
    with_program do |path, start|
      part = File.join(File.dirname(path), "keys.rb")
      File.write(path, "\nrequire_relative 'keys'\n")
      { "\nraise 'oops'" => "#{part}:2: oops", "x = 1\n)" => "#{path}:2: " }.each do |mistake, message|
        File.write(part, mistake)
        error = assert_raise(Obentou::Config::Invalid) { load(start) }
        assert_true error.message.start_with?(message), error.message
        assert_include error.message, "#{part}:2: "
        assert_include Obentou::Config.files, part
        assert_not_include Obentou::Config.files, start
      end
    end
  end

  private

  # Yields the path of a configuration, and a program below it that reads it.
  def with_program
    Dir.mktmpdir do |directory|
      path = File.join(File.realpath(directory), "c.rb")
      start = File.join(File.dirname(path), "obentou", "bin", "start.rb")
      FileUtils.mkdir_p(File.dirname(start))
      File.write(start, "Obentou::Config.load(#{path.dump})\n")
      yield path, start
    end
  end
end

# The files that a change of the configuration can be in.
class ConfigFilesTest < Test::Unit::TestCase
  include ConfigHelpers

  test "knows the files that it was read from" do
    with_parts do |path, part|
      File.write(part, "")
      Obentou::Config.load(path)
      assert_equal [File.realpath(part)], Obentou::Config.files
      File.write(path, "")
      Obentou::Config.load(path)
      assert_empty Obentou::Config.files
    end
  end

  data("fails" => "\nraise 'oops'", "is no Ruby" => "def (", "requires what is missing" => "require 'no_such_gem'")
  test "knows a file of the first reading that" do |mistake|
    with_parts do |path, part|
      File.write(part, mistake)
      assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(path) }
      assert_include Obentou::Config.files, File.realpath(part)
      File.write(part, "Obentou.configure { |config| config.scrollback 7 }")
      assert_equal 7, Obentou::Config.load(path).history_limit
      assert_equal [File.realpath(part)], Obentou::Config.files
    end
  end

  test "knows a file with a mistake that is a symbolic link to another directory" do
    with_parts do |path, part|
      Dir.mktmpdir do |directory|
        File.symlink(File.join(directory, "keys.rb"), part)
        ["raise 'oops'", "def ("].each do |mistake|
          File.write(part, mistake)
          Obentou::Config.load(nil)
          assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(path) }
          assert_include Obentou::Config.files, File.join(File.realpath(File.dirname(part)), "keys.rb")
        end
      end
    end
  end

  test "knows a required file that is not there yet" do
    with_parts do |path, part|
      assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(path) }
      assert_include Obentou::Config.files, File.join(File.realpath(File.dirname(part)), "keys.rb")
    end
  end

  test "a mistake forgets none of the files from before" do
    with_parts do |path, part|
      File.write(part, "")
      Obentou::Config.load(path)
      ["def (", "raise 'oops'"].each do |mistake|
        File.write(path, mistake)
        assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(path) }
        assert_include Obentou::Config.files, File.realpath(part)
      end
      Obentou::Config.load(nil)
      assert_empty Obentou::Config.files
    end
  end

  test "the files of another configuration, and libraries, are not its files" do
    with_parts do |path, part|
      File.write(part, "")
      Obentou::Config.load(path)
      with_parts do |other|
        File.write(other, "require 'optparse'\nOptionParser.new.parse!(['--x'])")
        assert_raise(Obentou::Config::Invalid) { Obentou::Config.load(other) }
        assert_equal [File.realpath(other)], Obentou::Config.files.map { |file| File.realpath(file) }.uniq
      end
      assert_raise(Obentou::Config::Invalid) { Obentou::Config.load("~no_such_user_of_obentou/config.rb") }
      assert_empty Obentou::Config.files
    end
  end
end

# Settings for what is shown and asked while programs run.
class ConfigBehaviourTest < Test::Unit::TestCase
  def config_of(name)
    platform = Obentou::Platform
    current = platform.current
    platform.instance_variable_set(:@current, name)
    Obentou::Config.new
  ensure
    platform.instance_variable_set(:@current, current)
  end

  test "a theme can follow the system" do
    config = Obentou::Config.new
    assert_nil config.theme_pair
    config.theme(light: :light, dark: "gruvbox")
    config.colors(cursor: "#123456")
    assert_equal %i[light dark], config.theme_pair.keys
    dark = config.color_theme(config.theme_pair[:dark])
    assert_equal [Obentou::Theme.fetch(:gruvbox).background, 0x123456], [dark.background, dark.cursor]
    config.theme(:solarized_dark)
    assert_nil config.theme_pair
    assert_equal Obentou::Theme.fetch(:solarized_dark).background, config.color_theme.background
  end

  test "chooses when to show notifications" do
    config = Obentou::Config.new
    assert_equal [:unfocused, 10], [config.notify_when, config.notify_after]
    config.notifications(when: "always", after: nil)
    assert_equal [:always, nil], [config.notify_when, config.notify_after]
    config.notifications(after: false)
    assert_equal [:unfocused, nil], [config.notify_when, config.notify_after]
  end

  test "asks and marks commands unless it is told not to" do
    config = Obentou::Config.new
    assert_equal [true] * 3, [config.confirms_paste, config.confirms_quit, config.marks_commands]
    config.confirm_paste false
    config.confirm_quit false
    config.command_marks false
    assert_equal [false] * 3, [config.confirms_paste, config.confirms_quit, config.marks_commands]
  end

  test "the plus key is written as itself" do
    config = Obentou::Config.new
    config.bind("ctrl++", :copy)
    config.bind("+", :paste)
    pressed = %w[ctrl+plus plus].map { |chord| Obentou::Input::KeyPress.parse(chord) }
    assert_equal(%i[copy paste], pressed.map { |press| config.binding_for(press) })
    config.unbind("ctrl++")
    assert_nil config.binding_for(pressed.first)
  end

  # On many keyboards, "+" needs Shift.
  data("alone" => ["ctrl+alt+plus", "ctrl+alt+shift+="], "with Shift" => ["ctrl+alt+shift+plus", "ctrl+alt+shift+="],
       "without other modifiers" => ["alt+plus", "alt+shift+="], "another sign" => ["ctrl+alt+?", "ctrl+alt+shift+/"])
  test "a binding with a sign runs when Shift gives it" do |(chord, pressed)|
    config = Obentou::Config.new
    config.bind(chord, :copy)
    assert_equal :copy, config.binding_for(Obentou::Input::KeyPress.parse(pressed))
    config.unbind(chord)
    assert_nil config.binding_for(Obentou::Input::KeyPress.parse(pressed))
  end

  data("a Mac" => [:macos, "cmd", "ctrl"], "another system" => [:linux, "ctrl", "cmd"])
  test "each default binding for a larger font can be removed on its own" do |(platform, modifier, other)|
    chords = ["#{modifier}+=", "#{modifier}+shift+=", "#{modifier}+plus"]
    presses = chords.map { |chord| Obentou::Input::KeyPress.parse(chord) }
    chords.each_with_index do |chord, index|
      config = config_of(platform)
      config.unbind(chord)
      expected = Array.new(3) { |place| place == index ? nil : :increase_font_size }
      assert_equal expected, presses.map { |press| config.binding_for(press) }, chord
    end
    config = config_of(platform)
    config.bind("#{other}+plus", :copy)
    assert_equal :copy, config.binding_for(Obentou::Input::KeyPress.parse("#{other}+shift+="))
  end

  test "a sign that the user binds runs in the place of a default that was removed" do
    config = config_of(:linux)
    config.unbind("ctrl+shift+=")
    config.bind("ctrl+plus", :copy)
    assert_equal :copy, config.binding_for(Obentou::Input::KeyPress.parse("ctrl+shift+="))
  end

  test "keeps patterns for hints" do
    config = Obentou::Config.new
    block = proc {}
    config.hint(/BUG-\d+/, &block)
    config.hint(/x/)
    assert_equal({ /BUG-\d+/ => block, /x/ => nil }, config.hints)
  end

  test "adds commands to the palette, and the last one of a name counts" do
    config = Obentou::Config.new
    assert_empty config.commands
    first, second, third = Array.new(3) { proc {} }
    config.command("Open dashboard", &first)
    config.command(:deploy, &second)
    config.command("Open dashboard", &third)
    assert_equal({ "Open dashboard" => third, "deploy" => second }, config.commands)
  end

  test "other programs control the terminal only when it is allowed" do
    config = Obentou::Config.new
    assert_false config.controlled_remotely
    config.remote_control true
    assert_true config.controlled_remotely
  end

  test "a window opens as it was closed unless it is told not to" do
    config = Obentou::Config.new
    assert_true config.restores_session
    config.restore_session false
    assert_false config.restores_session
  end

  test "has a status bar when a block gives its text" do
    config = Obentou::Config.new
    assert_nil config.status_block
    block = proc { "text" }
    config.status_bar(&block)
    assert_same block, config.status_block
  end

  test "a key opens the palette" do
    chord = Obentou::Platform.macos? ? "cmd+shift+p" : "ctrl+shift+p"
    assert_equal :command_palette, Obentou::Config.new.binding_for(Obentou::Input::KeyPress.parse(chord))
  end

  test "tells scripts when a command starts and ends" do
    config = Obentou::Config.new
    %i[command_started command_finished].each { |event| config.on(event) { nil } }
    assert_equal %i[command_started command_finished], config.hooks.keys
  end

  data("half a theme" => ["theme(dark: :gruvbox)", /light and a dark/],
       "no theme" => ["theme", /name of a theme/], "two kinds" => ["theme(:light, dark: :gruvbox)", /name of a theme/],
       "an unknown theme" => ["theme(light: :light, dark: :nope)", /unknown theme: nope/],
       "a number as the theme" => ["theme(5)", /unknown theme: 5 \(known: obentou, light/],
       "a number as one of two themes" => ["theme(light: 5, dark: :obentou)", /unknown theme: 5 \(known: obentou/],
       "a time" => ["notifications(when: :sometimes)", /sometimes.*unfocused, always, never/],
       "seconds" => ["notifications(after: -1)", /-1 is not a number/],
       "a yes in the place of seconds" => ["notifications(after: true)", /true is not a number/],
       "a command without a name" => ["command(' ') { }", /command needs a name, not " "/],
       "a command with nothing as its name" => ["command(nil) { }", /command needs a name, not nil/],
       "a command without a block" => ["command('x')", /command needs a block/],
       "a status bar without a block" => ["status_bar", /status_bar needs a block/],
       "a pattern" => ["hint(\"x\") { }", /regular expression, not "x"/])
  test "explains a mistake in the new settings" do |(setting, message)|
    error = assert_raise(ArgumentError) { Obentou::Config.new.instance_eval(setting) }
    assert_match message, error.message
  end
end

class ConfigEnvironmentTest < Test::Unit::TestCase
  # A failure must not print the environment, which can have secrets.
  test "takes the variables of the environment itself" do
    ENV["OBENTOU_TEST"] = "lunch"
    config = Obentou::Config.new
    taken = begin
      config.env(ENV)
      config.environment["OBENTOU_TEST"]
    rescue ArgumentError
      "an error"
    end
    assert_equal "lunch", taken
  ensure
    ENV.delete("OBENTOU_TEST")
  end
end
