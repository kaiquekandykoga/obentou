# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class ConfigWatchTest < Test::Unit::TestCase
  test "files that stay the same are no change" do
    with_files do |path|
      assert_equal [false, false, false], looks(watch(path), 3)
    end
  end

  test "a change is told once, when two looks in a row see the same" do
    with_files do |path|
      watch = watch(path)
      File.write(path, "longer than before")
      assert_equal [false, true, false, false], looks(watch, 4)
    end
  end

  test "a file with the size of before has another time" do
    with_files do |path|
      watch = watch(path)
      File.utime(File.atime(path), File.mtime(path) + Rational(1, 1_000_000), path)
      assert_equal [false, true, false], looks(watch, 3)
    end
  end

  # An editor can empty a file first, and write it in parts.
  test "a file that is still written is no change yet" do
    with_files do |path|
      watch = watch(path)
      ["", "a", "a longer", "a longer text"].each do |text|
        File.write(path, text)
        assert_false watch.changed?
      end
      assert_equal [true, false], looks(watch, 2)
    end
  end

  test "a file that takes the place of another one is a change" do
    with_files do |path, other|
      watch = watch(path)
      File.write(other, File.read(path))
      File.utime(File.atime(path), File.mtime(path), other)
      File.rename(other, path)
      assert_equal [false, true, false], looks(watch, 3)
    end
  end

  test "a file that is missing is no change, and neither is the same one that comes back" do
    with_files do |path, other|
      watch = watch(path)
      File.rename(path, other)
      assert_equal [false, false, false], looks(watch, 3)
      File.rename(other, path)
      assert_equal [false, false, false], looks(watch, 3)
    end
  end

  test "a file that comes back different is a change" do
    with_files do |path|
      watch = watch(path)
      File.delete(path)
      looks(watch, 3)
      File.write(path, "longer than before")
      assert_equal [false, true, false], looks(watch, 3)
    end
  end

  test "a file can be written later, with its directory" do
    with_files do |_, _, directory|
      path = File.join(directory, "later", "config.rb")
      watch = watch(path)
      assert_equal [false, false], looks(watch, 2)
      Dir.mkdir(File.dirname(path))
      File.write(path, "")
      assert_equal [false, true, false], looks(watch, 3)
    end
  end

  test "follows a symbolic link, and sees that it leads elsewhere" do
    with_files do |path, other, directory|
      link = File.join(directory, "link.rb")
      File.symlink(path, link)
      watch = watch(link)
      File.write(path, "longer than before")
      assert_equal [false, true, false], looks(watch, 3)

      File.write(other, "another one")
      File.delete(link)
      File.symlink(other, link)
      assert_equal [false, true, false], looks(watch, 3)
    end
  end

  test "watches the files that were found when the configuration was read" do
    with_files do |path, other|
      files = []
      watch = watch(path, files)
      File.write(other, "a part")
      assert_equal [false, false], looks(watch, 2)
      watch.reading { files << other }
      assert_equal [false, false], looks(watch, 2)
      File.write(other, "a longer part")
      assert_equal [false, true, false], looks(watch, 3)
      watch.reading { files.clear }
      File.write(other, "nobody requires it any more")
      assert_equal [false, false], looks(watch, 2)
    end
  end

  test "what was read is no change any more" do
    with_files do |path|
      watch = watch(path)
      File.write(path, "longer than before")
      watch.changed?
      assert_equal(:config, watch.reading { :config })
      assert_equal [false, false, false], looks(watch, 3)
    end
  end

  test "a change while the files are read is not lost, also when that fails" do
    with_files do |path|
      watch = watch(path)
      assert_raise(RuntimeError) do
        watch.reading do
          File.write(path, "longer than before")
          raise "a mistake"
        end
      end
      assert_equal [false, true, false], looks(watch, 3)
    end
  end

  test "a file that was missing when the configuration was read is a change when it is back" do
    with_files do |path, other|
      watch = watch(path)
      File.rename(path, other)
      watch.reading { nil }
      assert_equal [false, false], looks(watch, 2)
      File.rename(other, path)
      assert_equal [false, true, false], looks(watch, 3)
    end
  end

  # Without it, there would be nothing to read but the defaults.
  test "other files wait until the configuration itself is there" do
    with_files do |path, other, directory|
      File.write(other, "a part")
      watch = watch(path, [other])
      kept = File.join(directory, "kept.rb")
      File.rename(path, kept)
      File.write(other, "a longer part")
      assert_equal [false, false, false], looks(watch, 3)
      File.rename(kept, path)
      assert_equal [true, false], looks(watch, 2)
    end
  end

  test "a name that no file can have is a missing file" do
    assert_equal [false, false], looks(watch("/no\0pe"), 2)
    assert_equal [false, false], looks(watch("/dev/null/config.rb"), 2)
    assert_equal [false, false], looks(watch(nil), 2)
  end

  private

  def watch(path, files = []) = Obentou::ConfigWatch.new(path) { files }
  def looks(watch, count) = Array.new(count) { watch.changed? }

  # A file, the name of another one, and their directory.
  def with_files
    Dir.mktmpdir do |directory|
      path = File.join(directory, "config.rb")
      File.write(path, "before")
      yield path, File.join(directory, "other.rb"), directory
    end
  end
end
