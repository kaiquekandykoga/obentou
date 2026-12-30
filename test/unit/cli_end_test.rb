# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# How the command line ends when nobody reads any more, or when the user stops it.
class CliEndTest < Test::Unit::TestCase
  data(
    "help" => ["--help"], "version" => ["--version"], "integration" => %w[shell-integration zsh],
    "help of a command" => %w[icat --help], "doctor" => ["doctor"]
  )
  test "ends quietly when nobody reads its output" do |arguments|
    assert_equal [0, ""], run_without_reader(*arguments)
  end

  test "icat ends quietly when nobody reads its output" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "a.png")
      File.binwrite(path, Obentou::Graphics::Png.encode(1, 1, "\0" * 4))
      assert_equal [0, ""], run_without_reader("icat", path)
    end
  end

  # The output is sent when there is much of it, or at the end.
  test "ends quietly when nobody reads what was kept until the end" do
    assert_equal [0, ""], run_without_reader("--version", sync: false)
  end

  test "a broken pipe of the application is no end of the output" do
    assert_raise(Errno::EPIPE) { Obentou::Cli.new(["--no-config"], environment: {}, app: app_that_raises(Errno::EPIPE)).run }
  end

  data("icat" => %w[icat a.png], "doctor" => ["doctor"], "the terminal" => ["--no-config"])
  test "ends quietly when the user interrupts it" do |arguments|
    output = StringIO.new
    output.define_singleton_method(:write) { |*| raise Interrupt }
    errors = StringIO.new
    Dir.mktmpdir do |directory|
      File.binwrite(File.join(directory, "a.png"), "GIF89a")
      arguments = arguments.map { |word| word == "a.png" ? File.join(directory, word) : word }
      assert_equal 130,
                   Obentou::Cli.new(arguments, output:, errors:, environment: {}, app: app_that_raises(Interrupt)).run
    end
    assert_empty errors.string
  end

  private

  # Stands in for the application, which needs a display.
  def app_that_raises(error)
    Class.new do
      define_method(:initialize) { |*, **, &_| nil }
      define_method(:run) { raise error }
    end
  end

  # Returns the exit status and the errors.
  def run_without_reader(*arguments, sync: true)
    reading, writing = IO.pipe
    reading.close
    writing.sync = sync
    errors = StringIO.new
    [Obentou::Cli.new(arguments, output: writing, errors:, environment: {}).run, errors.string]
  ensure
    begin
      writing.close
    rescue Errno::EPIPE
      nil # What it could not send is still there.
    end
  end
end
