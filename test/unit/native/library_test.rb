# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"

class NativeLibraryTest < Test::Unit::TestCase
  Library = Obentou::Native::Library

  def candidates(platform, directories: [])
    Library.new("Demo", linux: "libDemo-2.0.so.0", platform:, directories:).candidates
  end

  test "asks the Linux loader for the versioned name first" do
    assert_equal ["libDemo-2.0.so.0", "libDemo.so"], candidates(:linux)
  end

  test "looks in the package manager directories of macOS" do
    assert_equal "/opt/x/lib/libDemo.dylib", candidates(:macos, directories: ["/opt/x/lib"]).first
    assert_include candidates(:macos), "libDemo.dylib"
  end

  test "finds the newest version on BSD, where numbers differ between releases" do
    Dir.mktmpdir do |directory|
      %w[libDemo.so.9.0 libDemo.so.10.2 libDemoOther.so.99].each { |name| FileUtils.touch(File.join(directory, name)) }
      found = candidates(:bsd, directories: [directory]).first(2).map { |path| File.basename(path) }
      assert_equal %w[libDemo.so.10.2 libDemo.so.9.0], found
    end
  end

  data("bsd" => %w[libDemo.so.3 libDemo.so], "linux" => [], "macos" => [])
  test "lists the installed files only on BSD, where the loader may not know their directory" do |expected|
    Dir.mktmpdir do |directory|
      %w[libDemo.so libDemo.so.3].each { |name| FileUtils.touch(File.join(directory, name)) }
      library = Library.new("Demo", linux: "libDemo.so.3", platform: data_label.to_sym, directories: [directory])
      assert_equal(expected.map { |name| File.join(directory, name) }, library.installed)
    end
  end

  test "finds the installed files of a directory whatever its name" do
    Dir.mktmpdir do |parent|
      directory = File.join(parent, "l[i]b{a,b}")
      FileUtils.mkdir_p(directory)
      FileUtils.touch(File.join(directory, "libDemo.so.3"))
      library = Library.new("Demo", linux: "libDemo.so.3", platform: :bsd, directories: [directory])
      assert_equal [File.join(directory, "libDemo.so.3")], library.installed
    end
  end

  test "explains how to install a missing library" do
    library = Library.new("NoSuchLibrary", linux: "libNoSuchLibrary.so.1", package: "nosuch")
    error = assert_raise(Obentou::Native::MissingLibrary) { library.open }
    assert_match(/nosuch/, error.message)
  end
end

class PlatformTest < Test::Unit::TestCase
  data("darwin25" => :macos, "linux-gnu" => :linux, "linux-musl" => :linux, "freebsd14.1" => :bsd,
       "openbsd7.6" => :bsd, "netbsd10" => :bsd, "dragonfly6.4" => :bsd)
  test "recognises supported systems" do |expected|
    assert_equal expected, Obentou::Platform.detect(data_label)
  end

  test "rejects other systems" do
    assert_raise(Obentou::Error) { Obentou::Platform.detect("mswin64") }
  end

  data("freebsd14.1" => true, "freebsd15.0" => true, "openbsd7.6" => false, "netbsd" => false,
       "dragonfly6.4" => false, "linux-gnu" => false, "darwin25" => false)
  test "tells FreeBSD from the other BSDs" do |expected|
    assert_equal expected, Obentou::Platform.freebsd?(data_label)
  end
end
