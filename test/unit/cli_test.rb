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
end
