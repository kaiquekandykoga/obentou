# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

class KittyFilesTest < Test::Unit::TestCase
  include TerminalHelpers

  Command = Obentou::Graphics::KittyCommand

  setup { @terminal = build_terminal(cols: 20, rows: 10) }

  def send_file(path, medium: "t")
    @terminal.feed("\e_Ga=T,f=24,s=1,v=1,i=1,t=#{medium};#{[path].pack("m0")}\e\\")
  end

  def write(*names)
    path = File.join(*names)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, "abc")
    path
  end

  data("shared memory" => ["/dev/shm/image.rgb", true], "directory in it" => ["/dev/shm/viewer/image.rgb", true],
       "other name" => ["/dev/shmem/image.rgb", false], "device" => ["/dev/zero", false],
       "process" => ["/proc/self/environ", false], "system" => ["/sys/kernel/notes", false],
       "home" => ["/home/me/image.rgb", true])
  test "reads files in shared memory, but nothing else that the system makes up" do |(path, readable)|
    assert_equal readable, Command.readable_path?(path)
  end

  data("shared memory" => ["/dev/shm/tty-graphics-protocol-1", true],
       "directory in it" => ["/dev/shm/tty-graphics-protocol-1/image.rgb", true],
       "no mark" => ["/dev/shm/image.rgb", false], "not temporary" => ["/home/me/tty-graphics-protocol-1", false],
       "other name" => ["/dev/shmem/tty-graphics-protocol-1", false])
  test "deletes only marked files in temporary directories" do |(path, deletable)|
    assert_equal deletable, Command.deletable_path?(path)
  end

  # A program on another computer, or in a sandbox, must not learn anything about files.
  test "all files that cannot be shown have the same answer" do
    Dir.mktmpdir do |directory|
      paths = ["/dev/null", "/nonexistent/x", directory, write(directory, "small"), write(directory, "secret")]
      paths.last(2).each { |path| File.binwrite(path, "ab") } # Too small, as root can read both.
      File.chmod(0, paths[4])
      paths.each { |path| send_file(path, medium: "f") }
      ["f=100", "f=24,s=1,v=1,o=z"].each do |format|
        @terminal.feed("\e_Ga=t,i=1,t=f,#{format};#{[paths[3]].pack("m0")}\e\\")
      end
      @terminal.feed("\e_Ga=t,i=1,t=f,O=-1,f=24,s=1,v=1;#{[paths[3]].pack("m0")}\e\\")
    end
    answers = @replies.scan(/\e_G.*?\e\\/)
    assert_equal 8, answers.size
    assert_equal ["\e_Gi=1;EBADF:cannot read the file\e\\"], answers.uniq
  end

  test "deletes a temporary file when a directory has the mark" do
    Dir.mktmpdir do |directory|
      path = write(directory, "tty-graphics-protocol-xyz", "x.rgb")
      send_file(path)
      assert_equal "\e_Gi=1;OK\e\\", @replies
      assert_false File.exist?(path)
    end
  end

  test "keeps a file whose mark is only in the name of a link" do
    Dir.mktmpdir do |directory|
      path = write(directory, "plain", "x.rgb")
      link = File.join(directory, "tty-graphics-protocol-link")
      File.symlink(File.dirname(path), link)
      send_file(File.join(link, "x.rgb"))
      assert_equal "\e_Gi=1;OK\e\\", @replies
      assert_true File.exist?(path)
    end
  end

  test "keeps a marked file that is not sent as a temporary one" do
    Dir.mktmpdir do |directory|
      path = write(directory, "tty-graphics-protocol-1.rgb")
      send_file(path, medium: "f")
      assert_true File.exist?(path)
    end
  end

  test "deletes from a temporary directory whose name is not ASCII" do
    Dir.mktmpdir do |directory|
      path = write(directory, "é", "tty-graphics-protocol-1.rgb")
      before = ENV.fetch("TMPDIR", nil)
      ENV["TMPDIR"] = File.dirname(path)
      send_file(path)
      assert_false File.exist?(path)
    ensure
      ENV["TMPDIR"] = before
    end
  end
end
