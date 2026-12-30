# frozen_string_literal: true

require "test_helper"
require "socket"
require "tmpdir"

class TmuxWindowSocketTest < Test::Unit::TestCase
  Server = Struct.new(:clients, :variable) do
    def run(command, *arguments)
      raise "another pane" unless arguments[0, 2] == ["-t", "%3"]

      command == "list-clients" ? clients : variable
    end
  end

  setup do
    @directory = Dir.mktmpdir
    Dir.mkdir(File.join(@directory, "obentou"))
    @servers = []
  end

  teardown do
    @servers.each(&:close)
    FileUtils.remove_entry(@directory)
  end

  test "is the one of the window that shows the pane" do
    listen(10, 20)
    assert_equal socket(20), find("5 200\n", parents: { 200 => 150, 150 => 20, 20 => 1 })
  end

  test "is the one of the client that was used last" do
    listen(10, 20)
    parents = { 100 => 10, 200 => 20, 300 => 1 }
    assert_equal socket(20), find("5 100\n7 200\n9 300\n", parents:)
    assert_equal socket(10), find("8 100\n7 200\n", parents:)
  end

  test "is the one that the session was told, when no client is in a window" do
    listen(10)
    assert_equal socket(10), find("5 100\n", parents: { 100 => 1 }, variable: "OBENTOU_SOCKET=#{socket(10)}\n")
  end

  data("removed" => "-OBENTOU_SOCKET\n", "closed" => "OBENTOU_SOCKET=/nope/11.sock\n", "nothing" => nil,
       "another name" => "OBENTOU_SOCKET=/dev/null\n")
  test "is unknown when the session was told" do |variable|
    assert_nil find(nil, variable:)
  end

  test "a circle of parents has an end" do
    assert_nil find("5 100\n", parents: { 100 => 101, 101 => 100 })
  end

  test "is found in the directory of the old one" do
    other = File.join(@directory, "20.sock")
    @servers << UNIXServer.new(other)
    assert_equal other, find("5 200\n", parents: { 200 => 20 }, old: File.join(@directory, "9.sock"))
  end

  test "is unknown outside tmux" do
    assert_nil Obentou::Tmux::WindowSocket.path({})
  end

  private

  def socket(pid) = File.join(@directory, "obentou", "#{pid}.sock")
  def listen(*pids) = pids.each { |pid| @servers << UNIXServer.new(socket(pid)) }

  def find(clients, parents: {}, variable: nil, old: nil)
    environment = { "XDG_RUNTIME_DIR" => @directory, "OBENTOU_SOCKET" => old }
    Obentou::Tmux::WindowSocket.new(Server.new(clients, variable), "%3", environment, parents: -> { parents }).path
  end
end
