# frozen_string_literal: true

require "test_helper"

class WorkingDirectoryTest < Test::Unit::TestCase
  WorkingDirectory = Obentou::Session::WorkingDirectory

  # What macOS fills in: the directory, and another one for the root.
  def on_macos(path, size: WorkingDirectory::INFO_SIZE)
    arguments = nil
    ask = lambda do |*values|
      arguments = values
      values[3][WorkingDirectory::PATH_OFFSET, path.bytesize] = path.b
      size
    end
    directory = WorkingDirectory.of(7, platform: :macos, ask:)
    assert_equal [7, 9, 0, 2352], arguments.values_at(0, 1, 2, 4)
    directory
  end

  test "reads the answer of macOS" do
    assert_equal(["/Users/me/弁当", Encoding::UTF_8], on_macos("/Users/me/弁当").then { |path| [path, path.encoding] })
    assert_equal 1024, on_macos("/#{"a" * 1023}").bytesize
  end

  data("an error" => ["/a", 0], "another size" => ["/a", 2360], "nothing" => ["", 2352], "no path" => ["a", 2352])
  test "takes nothing else for a directory" do |(path, size)|
    assert_nil on_macos(path, size:)
  end

  # What FreeBSD fills in: a record that ends soon after the path, padded to eight bytes.
  def on_freebsd(path, record: (368 + path.bytesize + 8) / 8 * 8, size: record, status: 0)
    arguments = nil
    ask = lambda do |*values|
      arguments = values.map(&:dup)
      values[2][0, 4] = [record].pack("i")
      values[2][368, path.bytesize] = path.b
      values[3].replace([size].pack("J"))
      status
    end
    directory = WorkingDirectory.of(7, platform: :freebsd, ask:)
    assert_equal [[1, 14, 42, 7].pack("i4"), 4, [1392].pack("J"), nil, 0], arguments.values_at(0, 1, 3, 4, 5)
    assert_equal 1392, arguments[2].bytesize
    directory
  end

  test "reads the answer of FreeBSD" do
    assert_equal(["/home/me/弁当", Encoding::UTF_8], on_freebsd("/home/me/弁当").then { |path| [path, path.encoding] })
    assert_equal "/", on_freebsd("/")
    assert_equal "/a", on_freebsd("/a", record: 1392)
    assert_equal 1023, on_freebsd("/#{"a" * 1022}").bytesize
  end

  data("an error" => ["/a", { status: -1 }], "nothing" => ["/a", { size: 0 }],
       "no room for a path" => ["/a", { size: 368 }], "an empty path" => ["", {}], "no path" => ["a", {}],
       "a size of zero" => ["/a", { record: 0, size: 376 }], "half a record" => ["/a", { record: 1392, size: 376 }],
       "more than there is room for" => ["/a", { size: 1400 }])
  test "takes nothing else of FreeBSD for a directory" do |(path, answer)|
    assert_nil on_freebsd(path, **answer)
  end

  test "does not know it on every system" do
    assert_nil WorkingDirectory.of(Process.pid, platform: :bsd)
    assert_nil WorkingDirectory.of(Process.pid, platform: :macos, ask: nil)
    assert_nil WorkingDirectory.of(Process.pid, platform: :freebsd, ask: nil)
  end
end
