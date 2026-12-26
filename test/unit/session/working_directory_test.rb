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

  test "does not know it on every system" do
    assert_nil WorkingDirectory.of(Process.pid, platform: :bsd)
    assert_nil WorkingDirectory.of(Process.pid, platform: :macos, ask: nil)
  end
end
