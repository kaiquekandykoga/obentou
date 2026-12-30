# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "stringio"
require "tmpdir"

class CliTest < Test::Unit::TestCase
  def run_cli(*arguments)
    @output = StringIO.new
    @errors = StringIO.new
    Obentou::Cli.new(arguments, output: @output, errors: @errors, environment: {}).run
  end

  test "prints its version and help" do
    assert_equal 0, run_cli("--version")
    assert_equal "obentou #{Obentou::VERSION}\n", @output.string
    assert_equal 0, run_cli("--help")
    assert_match(/Usage: obentou/, @output.string)
  end

  test "rejects unknown options" do
    assert_equal 2, run_cli("--nope")
    assert_match(/--nope/, @errors.string)
  end

  test "reads options and the command" do
    cli = Obentou::Cli.new(["--font-size", "18", "--no-config", "--", "vim", "-R", "x"])
    config = cli.config
    assert_equal 18, config.font_size
    assert_equal ["vim", "-R", "x"], config.shell_command
    assert_equal ["top"], Obentou::Cli.new(["--no-config", "-e", "top"]).config.shell_command
  end

  data(
    "after -e" => [["-e", "ls", "-la"], ["ls", "-la"]], "without -e" => [["ruby", "-v"], ["ruby", "-v"]],
    "after options" => [["--font-size", "18", "-e", "ls", "--help"], ["ls", "--help"]],
    "a -- of its own" => [["-e", "git", "log", "--", "x"], ["git", "log", "--", "x"]]
  )
  test "leaves the options of the command alone" do |(arguments, command)|
    output = StringIO.new
    assert_equal command, Obentou::Cli.new(["--no-config", *arguments], output:).config.shell_command
    assert_empty output.string
  end

  # Stands in for the application, which needs a display.
  class FakeApp
    class << self
      attr_accessor :last
    end
    attr_reader :config, :config_path, :problem, :command_required, :saved_state, :load_config

    def initialize(config, config_path: nil, problem: nil, command_required: false, saved_state: nil, &load_config)
      @config = config
      @config_path = config_path
      @problem = problem
      @command_required = command_required
      @saved_state = saved_state
      @load_config = load_config
      self.class.last = self
    end

    def run = 0
  end

  test "needs a command after -e" do
    [["-e"], ["-e", "--"]].each do |arguments|
      errors = StringIO.new
      assert_equal 2, Obentou::Cli.new(["--no-config", *arguments], errors:, app: FakeApp).run
      assert_equal "obentou: missing argument: -e\n", errors.string
    end
  end

  test "applies its options again when the configuration is read again" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "config.rb")
      File.write(path, "Obentou.configure { |config| config.font 'A', size: 15 }")
      Obentou::Cli.new(["--config", path, "--font-size", "20", "top", "-x"], app: FakeApp).run
      File.write(path, "Obentou.configure { |config| config.font 'B', size: 16 }")
      config = FakeApp.last.load_config.call
      assert_equal ["B", 20, ["top", "-x"]], [config.font_family, config.font_size, config.shell_command]
    end
  end

  data("a fraction" => ["13.5", 13.5], "a whole number" => ["13", 13])
  test "reads the font size" do |(text, size)|
    assert_same size, Obentou::Cli.new(["--no-config", "--font-size", text]).config.font_size
  end

  data("text" => "big", "too small" => "3.9")
  test "rejects a font size that is no size" do |size|
    assert_equal 2, run_cli("--no-config", "--font-size", size)
    assert_match(/\Aobentou: invalid argument: --font-size #{size}/, @errors.string)
  end

  data("small" => "1", "large" => "201")
  test "rejects a font size out of range" do |size|
    assert_equal 2, run_cli("--no-config", "--font-size", size)
    assert_equal "obentou: invalid argument: --font-size #{size} (not in 4..200)\n", @errors.string
  end

  test "reports a configuration file that is missing" do
    assert_equal 1, run_cli("--config", "/nope.rb")
    assert_match(%r{\Aobentou: /nope\.rb: .*\n\z}, @errors.string)
  end

  test "shows images with an escape sequence" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "a.png")
      File.binwrite(path, Obentou::Graphics::Png.encode(1, 1, "\0" * 4))
      assert_equal 0, run_cli("icat", path)
      terminal = Obentou::Terminal.new(cols: 10, rows: 3)
      terminal.feed(@output.string)
      assert_equal 1, terminal.screen.placements.size
      assert_equal 1, run_cli("icat", File.join(directory, "missing.png"))
      assert_match(/missing\.png/, @errors.string)
    end
  end

  test "shows the other images when one is missing" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "a.png")
      File.binwrite(path, Obentou::Graphics::Png.encode(1, 1, "\0" * 4))
      assert_equal 1, run_cli("icat", File.join(directory, "missing.png"), directory, path)
      assert_equal 1, @output.string.scan("File=inline=1").size
      assert_match(/\A.*missing\.png: No such file.*\n.*: Is a directory\n\z/, @errors.string)
    end
  end

  data("text" => "hello", "nothing" => "", "other XML" => "<?xml version=\"1.0\"?>\n<rss></rss>",
       "XML that has a picture in it" => "<?xml version=\"1.0\"?><page><a:svg/></page>",
       "a name that begins as the one of a picture" => "<svgs></svgs>", "a page" => "<!DOCTYPE html><html></html>",
       "a comment without an end" => "<!-- <svg>", "text with a P" => "P1 is a report", "P and a word" => "P6\nwidth 5",
       "P and an ordinal" => "P3 2nd draft", "P and a number without a space" => "P41 5", "P7" => "P7 the last\nWIDTH",
       "P and only a comment" => "P2\n# 5 5\n",
       "a film" => "\0\0\0\x18ftypisom\0\0\0\0")
  test "icat reports a file that is no picture" do |content|
    Dir.mktmpdir do |directory|
      path = File.join(directory, "notes.txt")
      File.write(path, content)
      assert_equal 1, run_cli("icat", path)
      assert_empty @output.string
      assert_equal "obentou: #{path} is not a picture\n", @errors.string
    end
  end

  # Another computer can show formats that this one cannot read.
  data("JPEG" => "\xFF\xD8\xFF\xE0", "WebP" => "RIFF\n\0\0\0WEBPVP8 ", "BMP" => "BM", "GIF" => "GIF89a",
       "SVG" => "\n<svg xmlns='http://a.b/svg'/>", "SVG and its declaration" => "<?xml version='1.0'?><svg>",
       "SVG with a mark of its encoding" => "\uFEFF<?xml version='1.0'?>\r\n<svg\n>",
       "SVG with a prefix" => "<?xml version='1.0'?><svg:svg xmlns:svg='x'>",
       "SVG after comments" => "<?xml version='1.0'?><!-- a > b --><!-- <rss> -->\n<?style x?><svg/>",
       "SVG after its type" => "<!-- x --><!DOCTYPE svg PUBLIC \"-//W3C//DTD SVG 1.1//EN\"\n\"http://a.b/c.dtd\">\n<svg>",
       "SVG after a type with entities" => "<!DOCTYPE svg [\n<!ENTITY a \"b\">\n]>\n<svg>",
       "PBM" => "P1 3 3\n", "PPM after comments" => "P6\n# by hand\n#\n 12 5\n255\n", "PAM" => "P7\nWIDTH 5\n",
       "PAM after a comment" => "P7\n# by hand\nWIDTH 5\n",
       **%w[avif avis heic heix heim heis hevc hevx hevm hevs mif1 msf1]
         .to_h { |brand| ["the brand #{brand}", "\0\0\0\x18ftyp#{brand}\0\0\0\0"] })
  test "icat knows other pictures by their first bytes" do |content|
    Dir.mktmpdir do |directory|
      path = File.join(directory, "picture")
      File.binwrite(path, content)
      assert_equal 0, run_cli("icat", path)
      assert_include @output.string, [content].pack("m0")
    end
  end

  test "icat decides quickly about a long file" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "long.xml")
      ["<!-- -->", "<!--", "<!DOCTYPE [] ", "<?x", " ", "<!DOCTYPE", "P1 # "].each do |part|
        File.write(path, part * 1_000_000)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        assert_equal 1, run_cli("icat", path), part
        assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1, part
      end
    end
  end

  # The terminal ignores longer sequences.
  test "icat reports a picture that is too large to send" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "large.png")
      File.binwrite(path, "\x89PNG\r\n\x1A\n".b)
      File.truncate(path, Obentou::Parser::STRING_LIMIT / 4 * 3)
      assert_equal 1, run_cli("icat", path)
      assert_empty @output.string
      assert_match(/large\.png is too large/, @errors.string)
    end
  end

  test "names of files can have any bytes" do
    name = "caf\xE9 弁当"
    assert_equal 1, run_cli("icat", "/nope/#{name}")
    assert_match(/No such file/, @errors.string.scrub)
    assert_equal 2, run_cli("--#{name}")
    assert_match(/invalid option/, @errors.string.scrub)
    [["ls", name], [name], ["-e", name]].each do |arguments|
      command = Obentou::Cli.new(["--no-config", *arguments]).config.shell_command
      assert_equal [name, Encoding::UTF_8], [command.last, command.last.encoding]
    end
    assert_equal 1, run_cli("--config", "/nope/#{name}.rb")
    assert_match(/cannot load/, @errors.string.scrub)
  end

  test "a configuration that is written later is found when it is read again" do
    with_config_home do |directory|
      Obentou::Cli.new([], app: FakeApp).run
      assert_equal 10_000, FakeApp.last.config.history_limit
      FileUtils.mkdir_p(File.join(directory, "obentou"))
      File.write(File.join(directory, "obentou", "config.rb"), "Obentou.configure { |config| config.scrollback 7 }")
      assert_equal 7, FakeApp.last.load_config.call.history_limit
      Obentou::Cli.new(["--no-config"], app: FakeApp).run
      assert_equal 10_000, FakeApp.last.load_config.call.history_limit
    end
  end

  data(
    "a syntax error" => "Obentou.configure do |config|\n  config.scrollback 7 7\nend",
    "an unknown setting" => "Obentou.configure do |config|\n  config.nope\nend",
    "a missing gem" => "Obentou.configure { |config| config.scrollback 7 }\nrequire 'no_such_gem'"
  )
  test "starts with the defaults when the usual configuration has a mistake" do |mistake|
    with_config_home do |directory|
      path = write_config(directory, mistake)
      FakeApp.last = nil
      errors = StringIO.new
      assert_equal 0, Obentou::Cli.new(["--font-size", "20", "top", "-x"], errors:, app: FakeApp).run
      config = FakeApp.last.config
      assert_equal [10_000, 20, ["top", "-x"]], [config.history_limit, config.font_size, config.shell_command]
      assert_match(/\A#{Regexp.escape(path)}:.*2/, FakeApp.last.problem)
      assert_raise(Obentou::Config::Invalid) { FakeApp.last.load_config.call }
      write_config(directory, "Obentou.configure { |config| config.scrollback 8 }")
      config = FakeApp.last.load_config.call
      assert_equal [8, 20, ["top", "-x"]], [config.history_limit, config.font_size, config.shell_command]
    end
  end

  test "a configuration without a mistake is no problem" do
    with_config_home do |directory|
      write_config(directory, "Obentou.configure { |config| config.scrollback 7 }")
      Obentou::Cli.new([], app: FakeApp).run
      assert_equal [7, nil], [FakeApp.last.config.history_limit, FakeApp.last.problem]
    end
  end

  test "does not start when the chosen configuration has a mistake" do
    with_config_home do |directory|
      path = write_config(directory, "\nnope")
      FakeApp.last = nil
      errors = StringIO.new
      assert_equal 1, Obentou::Cli.new(["--config", path], errors:, app: FakeApp).run
      assert_nil FakeApp.last
      assert_match(/\Aobentou: #{Regexp.escape(path)}:2: /, errors.string)
    end
  end

  test "only a command of the command line is required" do
    with_config_home do |directory|
      write_config(directory, "Obentou.configure { |config| config.shell 'fish' }")
      Obentou::Cli.new([], app: FakeApp).run
      assert_equal [["fish"], false], [FakeApp.last.config.shell_command, FakeApp.last.command_required]
      Obentou::Cli.new(["-e", "top"], app: FakeApp).run
      assert_equal [["top"], true], [FakeApp.last.config.shell_command, FakeApp.last.command_required]
    end
  end

  # A script can follow the program to its directory.
  test "finds the configuration again after the directory has changed" do
    Dir.mktmpdir do |directory|
      Dir.chdir(directory) do
        File.write("mine.rb", "Obentou.configure { |config| config.scrollback 7 }")
        Obentou::Cli.new(["--config", "mine.rb"], app: FakeApp).run
        Dir.chdir("/") { assert_equal 7, FakeApp.last.load_config.call.history_limit }
      end
    end
  end

  test "tells the application which file to watch" do
    with_config_home do |directory|
      watched = lambda do |*arguments|
        Obentou::Cli.new(arguments, app: FakeApp).run
        FakeApp.last.config_path
      end
      usual = File.join(directory, "obentou", "config.rb")
      assert_equal usual, watched.call
      write_config(directory, "")
      assert_equal usual, watched.call
      write_config(directory, "nope")
      assert_equal usual, watched.call
      assert_nil watched.call("--no-config")

      Dir.chdir(directory) do
        File.write("mine.rb", "Dir.chdir('/')")
        mine = File.expand_path("mine.rb")
        assert_equal mine, watched.call("--config", "mine.rb")
      end
    end
  end

  test "icat has help, and files with the name of an option" do
    assert_equal 0, run_cli("icat", "--help")
    assert_match(/Usage: obentou icat FILE/, @output.string)
    assert_equal 2, run_cli("icat", "--nope")
    assert_equal 1, run_cli("icat", "--", "--help")
    assert_match(/--help: No such file/, @errors.string)
  end

  test "icat names a file that it cannot read as the user did" do
    Dir.mktmpdir do |directory|
      missing = ["#{directory}/missing.png", "#{directory}/a @ b - c.png", "#{directory}/caf\xE9 @ x.png"]
      assert_equal 1, run_cli("icat", *missing, directory)
      lines = [*missing.map { |path| "obentou: #{path}: No such file or directory\n" },
               "obentou: #{directory}: Is a directory\n"]
      assert_equal lines.join.b, @errors.string.b
      assert_empty @output.string
    end
  end

  data("long" => "--help", "short" => "-h")
  test "doctor has help, which checks nothing" do |option|
    assert_equal 0, run_cli("doctor", option)
    assert_match(/\AUsage: obentou doctor\b/, @output.string)
    assert_not_include @output.string, "SDL2"
  end

  data("an unknown option" => ["--x", 2, "invalid option: --x"],
       "a word" => ["nonsense", 1, "doctor takes no arguments"])
  test "doctor checks nothing when it does not understand" do |(argument, status, message)|
    assert_equal status, run_cli("doctor", argument)
    assert_empty @output.string
    assert_equal "obentou: #{message}\n", @errors.string
  end

  data("zsh" => "precmd_functions", "bash" => "PROMPT_COMMAND")
  test "prints the integration of a shell" do |content|
    assert_equal 0, run_cli("shell-integration", data_label)
    assert_include @output.string, content
    assert_include @output.string, "obentou shell-integration #{data_label}"
    assert_empty @errors.string
  end

  # The output is meant for the shell, which has to ignore this.
  test "says that fish needs no integration" do
    assert_equal 0, run_cli("shell-integration", "fish")
    assert_match(/\A# fish 4\.1 .*\n\z/, @output.string)
  end

  data("another shell" => %w[tcsh], "a path" => %w[../cli], "nothing" => [], "two" => %w[zsh bash])
  test "reports a shell without an integration" do |shells|
    assert_equal 1, run_cli("shell-integration", *shells)
    assert_empty @output.string
    assert_match(/\Aobentou: shell-integration needs one of zsh, bash, fish\b.*\n\z/, @errors.string)
  end

  test "shell-integration has help, and the help of the program names it" do
    assert_equal 0, run_cli("shell-integration", "--help")
    assert_match(/Usage: obentou shell-integration/, @output.string)
    assert_equal 0, run_cli("--help")
    assert_match(/obentou shell-integration/, @output.string)
  end

  test "the help of the program names @" do
    assert_equal 0, run_cli("--help")
    assert_match(/obentou @ COMMAND/, @output.string)
  end

  test "the package has the scripts for the shells" do
    root = File.expand_path("../..", __dir__)
    files = Dir.chdir(root) { Gem::Specification.load("obentou.gemspec").files }
    %w[zsh bash].each { |shell| assert_include files, "lib/obentou/shell_integration/obentou.#{shell}" }
  end

  private

  def write_config(directory, text)
    FileUtils.mkdir_p(File.join(directory, "obentou"))
    File.join(directory, "obentou", "config.rb").tap { |path| File.write(path, text) }
  end

  def with_config_home
    before = ENV.fetch("XDG_CONFIG_HOME", nil)
    Dir.mktmpdir do |directory|
      ENV["XDG_CONFIG_HOME"] = directory
      yield directory
    end
  ensure
    ENV["XDG_CONFIG_HOME"] = before
  end
end

class CliSavedStateTest < Test::Unit::TestCase
  test "only a terminal without a command opens as it was closed" do
    app = CliTest::FakeApp
    run = ->(*arguments) { Obentou::Cli.new(["--no-config", *arguments], app:).run && app.last.saved_state }
    assert_instance_of Obentou::SavedState, run.call
    assert_instance_of Obentou::SavedState, run.call("--font-size", "20")
    assert_nil run.call("-e", "ls")
    assert_nil run.call("ls")
  end
end
