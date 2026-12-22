# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

class CliTest < Test::Unit::TestCase
  def run_cli(*arguments)
    @output = StringIO.new
    @errors = StringIO.new
    Obentou::Cli.new(arguments, output: @output, errors: @errors).run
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
    assert_equal ["vim", "-R", "x"], config.command
    assert_equal ["top"], Obentou::Cli.new(["--no-config", "-e", "top"]).config.command
  end

  data(
    "after -e" => [["-e", "ls", "-la"], ["ls", "-la"]], "without -e" => [["ruby", "-v"], ["ruby", "-v"]],
    "after options" => [["--font-size", "18", "-e", "ls", "--help"], ["ls", "--help"]],
    "a -- of its own" => [["-e", "git", "log", "--", "x"], ["git", "log", "--", "x"]]
  )
  test "leaves the options of the command alone" do |(arguments, command)|
    output = StringIO.new
    assert_equal command, Obentou::Cli.new(["--no-config", *arguments], output:).config.command
    assert_empty output.string
  end

  # Stands in for the application, which needs a display.
  class FakeApp
    class << self
      attr_accessor :last
    end
    attr_reader :config, :load_config

    def initialize(config, &load_config)
      @config = config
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
      assert_equal ["B", 20, ["top", "-x"]], [config.font_family, config.font_size, config.command]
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
      assert_match(/\A.*missing\.png\n.*directory.*\n\z/i, @errors.string)
    end
  end

  test "icat has help, and files with the name of an option" do
    assert_equal 0, run_cli("icat", "--help")
    assert_match(/Usage: obentou icat FILE/, @output.string)
    assert_equal 2, run_cli("icat", "--nope")
    assert_equal 1, run_cli("icat", "--", "--help")
    assert_match(/No such file.*--help/, @errors.string)
  end
end
