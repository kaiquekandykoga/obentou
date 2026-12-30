# frozen_string_literal: true

require "test_helper"
require "socket"
require "stringio"
require "tmpdir"

# The command line in a pane of tmux.
class CliTmuxTest < Test::Unit::TestCase
  PASSTHROUGH = /\ePtmux;((?:\e\e|[^\e])*)\e\\/

  FakeServer = Struct.new(:answer, :questions) do
    def run(*arguments)
      (self.questions ||= []) << arguments
      answer
    end
  end

  # Stands in for Obentou::Tmux.
  FakeTmux = Struct.new(:the_server) do
    def server(_environment) = the_server
    def pane(environment) = environment["TMUX_PANE"]
  end

  def run_cli(*arguments, answer: "on,80,10,20,256,RGB,title\n",
              environment: { "TMUX" => "/tmp/x,1,0", "TMUX_PANE" => "%3" })
    @output = StringIO.new
    @errors = StringIO.new
    tmux = FakeTmux.new(answer && FakeServer.new(answer))
    Obentou::Cli.new(arguments, output: @output, errors: @errors, environment:, tmux:).run
  end

  def show(width, height, data: Obentou::Graphics::Png.encode(width, height, "\0" * (4 * width * height)), **)
    Dir.mktmpdir do |directory|
      path = File.join(directory, "a.png")
      File.binwrite(path, data)
      @status = run_cli("icat", path, **)
    end
    commands = @output.string.b.scan(PASSTHROUGH).map { |(inner)| inner.gsub("\e\e", "\e") }
    @chunks = commands.map { |command| command.match(/\A\e_G([^;]*);([^\e]*)\e\\\z/n).captures }
    @keys = @chunks[0].to_a[0].to_s.split(",").to_h { |pair| pair.split("=") }
    @rows = @output.string.b.gsub(PASSTHROUGH, "").force_encoding("UTF-8")
  end

  test "icat sends the image through tmux, and its text to the pane" do
    data = Obentou::Graphics::Png.encode(100, 100, Random.new(1).bytes(40_000))
    show(100, 100, data:)
    assert_equal 0, @status
    assert_equal({ "a" => "T", "U" => "1", "q" => "2", "f" => "100", "c" => "10", "r" => "5", "m" => "1" },
                 @keys.except("i"))
    assert_operator @chunks.size, :>, 5
    assert_equal "#{"1" * (@chunks.size - 1)}0", @chunks.map { |keys, _| keys[/m=(\d)/, 1] }.join
    assert_equal [4096], @chunks[..-2].map { |_, text| text.bytesize }.uniq
    assert_equal data, @chunks.map(&:last).join.unpack1("m0")
    expected = Obentou::Graphics::Placeholder.rows(id: Integer(@keys["i"]), cols: 10, rows: 5)
    assert_equal "#{expected.join("\n")}\n", @rows
  end

  data("small" => [1, 1, "1", "1"], "a part of a cell" => [11, 21, "2", "2"], "too wide" => [1600, 200, "80", "5"],
       "too high" => [100, 11_880, "5", "297"])
  test "icat keeps the shape of an image and the limits of the pane" do |(width, height, cols, rows)|
    show(width, height, data: header(width, height))
    assert_equal [cols, rows], @keys.values_at("c", "r")
  end

  test "icat guesses the size of a cell that tmux does not know" do
    show(100, 100, answer: "on,80,,\n")
    assert_equal %w[10 5], @keys.values_at("c", "r")
  end

  data("256 colors" => "on,80,10,20,256,title\n", "an unknown terminal" => "on,80,10,20,\n")
  test "icat uses an id that survives a tmux without true color" do |answer|
    20.times do
      show(1, 1, answer:)
      assert_include 16..255, @keys["i"].to_i
      assert_include @rows, "\e[38;5;#{@keys["i"]}m"
    end
  end

  test "icat turns other formats into PNG" do
    gif = ["474946383961010001008000 00FF0000000000 2C000000000100010000 02024401003B".delete(" ")].pack("H*")
    show(1, 1, data: gif)
    image = Obentou::Graphics::Png.decode(@chunks.map(&:last).join.unpack1("m0"))
    assert_equal [1, 1, [255, 0, 0]], [image.width, image.height, image.pixels.bytes.first(3)]
  end

  data("cut off" => "GIF89a", "without a size" => "\x89PNG\r\n\x1A\n".b)
  test "icat reports a picture that is broken" do |data|
    show(1, 1, data:)
    assert_equal 1, @status
    assert_match(/\Aobentou: .*a\.png: .+\n\z/, @errors.string)
    assert_empty @output.string
  end

  data("off" => "off", "off as a number" => "0")
  test "icat names the setting that keeps images back" do |value|
    show(1, 1, answer: "#{value},80,10,20\n")
    assert_equal 1, @status
    assert_empty @output.string
    assert_match(/allow-passthrough/, @errors.string)
    assert_include @errors.string, Obentou::Tmux::Configuration::SETTINGS["allow-passthrough"]
  end

  test "icat works before tmux had the setting" do
    show(1, 1, answer: ",80,10,20\n")
    assert_equal 0, @status
  end

  data("no answer" => nil, "nonsense" => "x\n")
  test "icat reports a tmux that does not answer" do |answer|
    show(1, 1, answer:)
    assert_equal 1, @status
    assert_equal "obentou: tmux does not answer\n", @errors.string
  end

  test "icat needs no tmux outside of it" do
    show(1, 1, environment: {}, answer: nil)
    assert_match(/\A\e\]1337;File=inline=1/, @output.string)
  end

  test "tmux-config prints lines for tmux" do
    assert_equal 0, run_cli("tmux-config", environment: {})
    lines = @output.string.lines(chomp: true)
    assert_equal Obentou::Tmux::Configuration::SETTINGS.values, lines.grep(/\Aset /)
  end

  test "tmux-config has help, which prints no lines for tmux" do
    assert_equal 0, run_cli("tmux-config", "--help")
    assert_include @output.string, "obentou tmux-config >> ~/.tmux.conf"
    assert_not_include @output.string, "set -"
  end

  test "tmux-config takes no arguments, and is in the help" do
    assert_equal 1, run_cli("tmux-config", "x")
    assert_equal "obentou: tmux-config takes no arguments\n", @errors.string
    run_cli("--help")
    assert_match(/obentou tmux-config/, @output.string)
  end

  # Stands in for the client of the remote control.
  FakeRemote = Struct.new(:path) do
    def call(*) = path
  end

  test "@ reaches the window that shows the pane, and not the one that it was opened in" do
    Dir.mktmpdir do |directory|
      environment = { "TMUX" => "/tmp/x,1,0", "TMUX_PANE" => "%3", "XDG_RUNTIME_DIR" => directory,
                      "OBENTOU_SOCKET" => "/old/1.sock" }
      assert_equal "/old/1.sock\n", ask_window("5 #{Process.pid}\n", environment)
      path = File.join(directory, "obentou", "#{Process.pid}.sock")
      Dir.mkdir(File.dirname(path))
      UNIXServer.open(path) do
        assert_equal "#{path}\n", ask_window("5 #{Process.pid}\n", environment)
        assert_equal "/old/1.sock\n", ask_window("5 #{Process.pid}\n", environment.except("TMUX"))
      end
    end
  end

  private

  def ask_window(answer, environment)
    output = StringIO.new
    tmux = FakeTmux.new(FakeServer.new(answer))
    assert_equal 0, Obentou::Cli.new(%w[@ get-text], output:, environment:, remote: FakeRemote, tmux:).run
    output.string
  end

  # Only the size of the picture counts for its cells.
  def header(width, height)
    "\x89PNG\r\n\x1A\n".b + Obentou::Graphics::Png.chunk("IHDR", [width, height, 8, 6, 0, 0, 0].pack("NNC5"))
  end
end
