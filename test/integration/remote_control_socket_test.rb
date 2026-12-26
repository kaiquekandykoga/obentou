# frozen_string_literal: true

require "remote_control_helpers"

class RemoteControlSocketTest < Test::Unit::TestCase
  include RemoteControlHelpers

  test "only the user can reach the socket" do
    before = File.umask(0)
    start
    assert_equal %w[700 600], [mode(File.dirname(@path)), mode(@path)]
    assert_equal 0, File.umask
  ensure
    File.umask(before)
  end

  test "makes a directory of the user private" do
    Dir.mkdir(File.dirname(@path))
    File.chmod(0o777, File.dirname(@path))
    start
    assert_equal "700", mode(File.dirname(@path))
  end

  test "does not follow a link to a directory" do
    Dir.mkdir(File.join(@root, "elsewhere"), 0o755)
    File.symlink(File.join(@root, "elsewhere"), File.dirname(@path))
    assert_match(/run is not a directory/, error_of { start })
    assert_equal "755", mode(File.join(@root, "elsewhere"))
    assert_empty Dir.children(File.join(@root, "elsewhere"))
  end

  test "does not take a file for a directory" do
    File.write(File.dirname(@path), "")
    assert_match(/run is not a directory/, error_of { start })
  end

  test "does not use the directory of somebody else" do
    omit "root owns every directory of the system" if Process.uid.zero?
    @path = "/usr/#{Process.pid}.sock"
    assert_match(%r{/usr belongs to another user}, error_of { start })
  end

  test "replaces the socket that a crash has left" do
    leave_socket(@path)
    start_answering { |request| request.answer(1) }
    assert_equal 1, read_answer(connect(CLEAR))["result"]
  end

  test "does not replace a file" do
    FileUtils.mkdir_p(File.dirname(@path))
    File.write(@path, "mine")
    assert_match(/cannot listen at .*\.sock: /, error_of { start })
    assert_equal "mine", File.read(@path)
  end

  test "removes the sockets of processes that have ended" do
    directory = File.dirname(@path)
    ended = Process.spawn("true").tap { |pid| Process.wait(pid) }
    kept = ["#{Process.ppid}.sock", "1.sock", "0.sock", "a#{ended}.sock", "#{ended}.socket", "#{"9" * 30}.sock"]
    ["#{ended}.sock", *kept].each { |name| leave_socket(File.join(directory, name)) }
    start
    assert_equal [*kept, File.basename(@path)].sort, Dir.children(directory).sort
  end

  test "keeps a file with the name of a socket" do
    FileUtils.mkdir_p(File.dirname(@path))
    ended = Process.spawn("true").tap { |pid| Process.wait(pid) }
    file = File.join(File.dirname(@path), "#{ended}.sock")
    File.write(file, "")
    start
    assert_true File.exist?(file)
  end

  test "explains a path that is too long" do
    @path = File.join(@root, "a" * 120, "1.sock")
    assert_match(/cannot listen at .*too long/, error_of { start })
  end

  test "explains an error of the system" do
    @path = File.join(@root, "missing", "run", "1.sock")
    assert_match(/cannot listen at .*: No such file or directory/, error_of { start })
  end

  test "close removes the socket and ends the connections and threads" do
    around do
      before = Thread.list
      start
      client = connect
      waiting = connect(CLEAR)
      take
      2.times { @server.close }
      assert_false File.exist?(@path)
      [client, waiting].each { |known| assert_ended(known) }
      assert_empty((Thread.list - before).select(&:alive?))
      assert_nil @server.take
      assert_false @server.request?
    end
  end

  # An error in the terminal must not come out of here.
  test "close works when the thread has failed" do
    around do
      known = Thread.list
      @server = RemoteControl::Server.new(@path) do
        Thread.current.report_on_exception = false
        raise "no window"
      end
      connect(CLEAR)
      wait_until { (Thread.list - known).none? { |thread| thread.alive? && thread.name == "remote control" } }
      assert_nothing_raised { @server.close }
      assert_false File.exist?(@path)
    end
  end

  test "close leaves the socket of another server" do
    start
    first = @server
    start
    first.close
    assert_true File.socket?(@path)
    @server.close
    assert_false File.exist?(@path)
  end

  test "close does not mind that the directory is gone" do
    start
    FileUtils.rm_rf(File.dirname(@path))
    assert_nothing_raised { @server.close }
  end

  data("no file" => 0, "a few files" => 2)
  test "explains at the start that no more files can be opened" do |left|
    around do
      script = <<~RUBY
        require "obentou"
        server = Obentou::RemoteControl::Server
        Process.setrlimit(:NOFILE, 64)
        files = []
        begin
          loop { files << File.open(File::NULL) }
        rescue Errno::EMFILE
          files.pop(ARGV.last.to_i).each(&:close)
        end
        begin
          server.new(ARGV.first)
        rescue Obentou::Error => e
          puts e.message
        end
      RUBY
      output, errors, = run_script(script, @path, left.to_s)
      assert_match(/\Acannot listen at .*\.sock: Too many open files\n\z/, output, errors)
      assert_false File.exist?(@path)
    end
  end

  # Files run out in another process, not in this one. Linux keeps the client
  # that could not be accepted, and macOS drops it.
  test "goes on when no more files can be opened, without working all the time" do
    around do
      script = <<~'RUBY'
        require "obentou"
        require "socket"
        woken = Queue.new
        server = Obentou::RemoteControl::Server.new(ARGV.first) { woken << true }
        client = Socket.new(:UNIX, :STREAM)
        Process.setrlimit(:NOFILE, 64)
        files = []
        begin
          loop { files << File.open(File::NULL) }
        rescue Errno::EMFILE
        end
        client.connect(Socket.sockaddr_un(ARGV.first))
        begin
          client.write(%({"command":"clear"}\n))
        rescue Errno::EPIPE, Errno::ENOTCONN
          # macOS can drop the client before it writes.
        end
        before = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
        abort "a file was left" if woken.pop(timeout: 0.6)
        busy = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - before
        files.each(&:close)
        client = UNIXSocket.new(ARGV.first)
        client.write(%({"command":"late"}\n))
        loop do
          woken.pop(timeout: 5) or abort "it has ended"
          request = server.take
          request.answer(request.command)
          break if request.command == "late"
        end
        puts client.gets, busy < 0.2
        server.close
      RUBY
      output, errors, status = run_script(script, @path)
      assert_true status.success?, errors
      assert_equal %({"ok":true,"result":"late"}\ntrue\n), output
    end
  end
end
