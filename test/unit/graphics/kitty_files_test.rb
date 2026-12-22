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
