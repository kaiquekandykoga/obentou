# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "socket"
require "timeout"
require "tmpdir"

# Starts servers and clients in a directory of their own.
module RemoteControlHelpers
  RemoteControl = Obentou::RemoteControl
  LIMIT = RemoteControl::Protocol::REQUEST_LIMIT
  CLEAR = %({"command":"clear"}\n)
  # What systems report to a client that writes after the server hung up.
  HUNG_UP = [Errno::EPIPE, Errno::ECONNRESET, Errno::ENOTCONN].freeze

  # Systems allow about 100 bytes for the path of a socket.
  def setup
    @root = Dir.mktmpdir("ob", "/tmp")
    @path = File.join(@root, "run", "#{Process.pid}.sock")
    @clients = []
  end

  def teardown
    @answering&.kill
    @server&.close
    @clients.each { |client| client.close unless client.closed? }
  ensure
    FileUtils.rm_rf(@root)
  end

  def around(&) = Timeout.timeout(20, &)

  def start(**)
    @woken = Queue.new
    @server = RemoteControl::Server.new(@path, **) { @woken << true }
  end

  # Stands in for the main thread of the application.
  def start_answering(**, &answer)
    start(**)
    @answering = Thread.new do
      loop do
        @woken.pop
        while (request = @server.take) do answer.call(request) end
      end
    end
  end

  # A server that refuses a client can hang up before the client writes. What it
  # said can still be read.
  def connect(*lines)
    UNIXSocket.new(@path).tap do |client|
      @clients << client
      lines.each { |line| client.write(line) }
    rescue *HUNG_UP
      nil
    end
  end

  def read_answer(client)
    assert_not_nil client.wait_readable(5), "there is no answer"
    JSON.parse(client.gets)
  end

  # Systems report the end of a connection in one way or the other.
  def assert_ended(client)
    assert_not_nil client.wait_readable(5), "the connection is still open"
    assert_nil client.gets
  rescue Errno::ECONNRESET
    nil
  end

  def take
    assert_not_nil @woken.pop(timeout: 5), "nothing woke up the main thread"
    @server.take
  end

  def wait_until
    100.times { yield ? return : sleep(0.05) }
    flunk "it did not happen"
  end

  def error_of(&) = assert_raise(Obentou::Error, &).message
  def mode(path) = format("%o", File.stat(path).mode & 0o777)

  def leave_socket(path)
    FileUtils.mkdir_p(File.dirname(path))
    UNIXServer.new(path).close # Ruby leaves the file, as a crash does.
  end

  # Runs a script with the library in another process.
  def run_script(script, *, environment: {})
    Open3.capture3(environment, RbConfig.ruby, "-I#{File.expand_path("../lib", __dir__)}", "-e", script, "--",
                   *)
  end
end
