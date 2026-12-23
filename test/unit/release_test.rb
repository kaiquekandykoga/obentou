# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "stringio"
require "tmpdir"
require_relative "../../script/release"

# Releases a small repository in a temporary directory to a local origin.
class ReleaseTest < Test::Unit::TestCase
  # Neither the settings of the user nor a surrounding git command may reach the repositories of the test.
  GIT_ENVIRONMENT = {
    "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1",
    "GIT_DIR" => nil, "GIT_WORK_TREE" => nil, "GIT_INDEX_FILE" => nil
  }.freeze
  SETTINGS = {
    "user.name" => "Test", "user.email" => "test@example.com",
    "commit.gpgsign" => "false", "tag.gpgsign" => "false", "maintenance.auto" => "false"
  }.freeze

  VERSION_FILE = "lib/obentou/version.rb"
  LOCK_FILE = "Gemfile.lock"

  setup do
    @environment = GIT_ENVIRONMENT.to_h { |name, _| [name, ENV.fetch(name, nil)] }
    ENV.update(GIT_ENVIRONMENT)
    @directory = Dir.mktmpdir("obentou-release")
    @origin = "#{@directory}/origin.git"
    @root = "#{@directory}/work"
    @output = StringIO.new
    create_repositories
  end

  teardown do
    FileUtils.rm_rf(@directory)
    ENV.update(@environment)
  end

  data("patch" => [:patch, "1.2.4"], "minor" => [:minor, "1.3.0"], "major" => [:major, "2.0.0"])
  test "bumps the version" do |(level, version)|
    release(level)
    assert_equal version_file(version), read(VERSION_FILE)
    assert_equal lock_file(version), read(LOCK_FILE)
    assert_equal "Release #{version}", git("log", "-1", "--format=%B")
    assert_equal [LOCK_FILE, VERSION_FILE], git("diff", "--name-only", "HEAD~1", "HEAD").lines(chomp: true)
    assert_empty git("status", "--porcelain")
    assert_released version
  end

  test "releases the current version without a commit" do
    head = git("rev-parse", "HEAD")
    release(:current)
    assert_equal head, git("rev-parse", "HEAD")
    assert_equal version_file("1.2.3"), read(VERSION_FILE)
    assert_released "1.2.3"
  end

  test "runs the checks before it changes anything" do
    before = state
    seen = nil
    release(:patch, checks: -> { seen = state })
    assert_equal before, seen
  end

  data(
    "another branch" => ["master", ->(test) { test.git("switch", "--quiet", "-c", "topic") }],
    "a changed file" => ["not clean", ->(test) { test.write("README.md", "changed") }],
    "an untracked file" => ["not clean", ->(test) { test.write("new.rb", "") }],
    "a commit that origin does not have" => ["origin/master", ->(test) { test.commit("ahead") }],
    "a commit that only origin has" => ["origin/master", :fall_behind.to_proc],
    "an existing tag" => ["v1.2.4 already exists", ->(test) { test.git("tag", "v1.2.4") }],
    "a lock file without the checksum" => [LOCK_FILE, :drop_checksum.to_proc]
  )
  test "refuses" do |(message, prepare)|
    prepare.call(self)
    assert_refused(message)
  end

  test "refuses when the checks fail" do
    assert_refused("checks failed", checks: -> { false })
  end

  test "refuses a tag that only origin has" do
    git("tag", "v1.2.4")
    git("push", "--quiet", "origin", "v1.2.4")
    git("tag", "-d", "v1.2.4")
    error = assert_raise(Release::Error) { release(:patch) }
    assert_include error.message, "v1.2.4 already exists"
    assert_equal version_file("1.2.3"), read(VERSION_FILE)
  end

  data("a bump" => [:patch, "v1.2.4", "commit and the tag"], "the current version" => [:current, "v1.2.3", "The tag"])
  test "says how to repeat a failed push" do |(level, tag, what)|
    git("remote", "set-url", "--push", "origin", "#{@directory}/missing.git")
    error = assert_raise(Release::Error) { release(level) }
    assert_include error.message, what
    assert_include error.message, "git push --atomic origin master #{tag}"
    assert_equal tag, git("tag", "--list")
    assert_empty @output.string
  end

  def git(*, root: @root)
    output, status = Open3.capture2e("git", *, chdir: root)
    assert status.success?, output
    output.strip
  end

  def write(path, content)
    file = "#{@root}/#{path}"
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, content)
  end

  def commit(message)
    git("add", "--all")
    git("commit", "--quiet", "--allow-empty", "-m", message)
  end

  # Another clone has pushed, and this one has not fetched yet.
  def fall_behind
    commit("behind")
    git("push", "--quiet", "origin", "master")
    git("reset", "--quiet", "--hard", "HEAD~1")
    git("update-ref", "refs/remotes/origin/master", "HEAD")
  end

  def drop_checksum
    write(LOCK_FILE, read(LOCK_FILE).sub(/^  obentou \(.*\n/, ""))
    commit("drop")
    git("push", "--quiet", "origin", "master")
  end

  private

  def create_repositories
    git("init", "--quiet", "--bare", "-b", "master", @origin, root: @directory)
    git("init", "--quiet", "-b", "master", @root, root: @directory)
    SETTINGS.each { |name, value| git("config", name, value) }
    git("remote", "add", "origin", @origin)
    write("README.md", "obentou")
    write(VERSION_FILE, version_file("1.2.3"))
    write(LOCK_FILE, lock_file("1.2.3"))
    commit("First")
    git("push", "--quiet", "origin", "master")
  end

  def release(level, checks: -> { true })
    Release.new(@root, checks:, output: @output).public_send(level)
  end

  def read(path) = File.read("#{@root}/#{path}")

  def state
    [read(VERSION_FILE), read(LOCK_FILE), git("rev-parse", "HEAD"), git("tag", "--list"), git("status", "--porcelain"),
     git("for-each-ref", root: @origin)]
  end

  def assert_refused(message, **)
    before = state
    error = assert_raise(Release::Error) { release(:patch, **) }
    assert_include error.message, message
    assert_equal 1, error.message.lines.size
    assert_equal before, state
    assert_empty @output.string
  end

  def assert_released(version)
    tag = "v#{version}"
    assert_equal "tag", git("cat-file", "-t", tag)
    assert_equal "obentou #{version}", git("tag", "--list", "--format=%(contents)", tag)
    assert_equal git("rev-parse", "HEAD"), git("rev-parse", "#{tag}^{commit}")
    assert_equal git("rev-parse", "HEAD"), git("rev-parse", "master", root: @origin)
    assert_equal git("rev-parse", tag), git("rev-parse", tag, root: @origin)
    assert_include @output.string, version
  end

  def version_file(version)
    <<~RUBY
      module Obentou
        VERSION = "#{version}"
      end
    RUBY
  end

  # The gem "other" has the version of obentou before the release.
  def lock_file(version)
    <<~LOCK
      PATH
        remote: .
        specs:
          obentou (#{version})
            fiddle (~> 1.1)

      GEM
        remote: https://rubygems.org/
        specs:
          other (1.2.3)
          other-obentou (1.2.3)

      DEPENDENCIES
        obentou!

      CHECKSUMS
        obentou (#{version})
        other (1.2.3) sha256=00
        other-obentou (1.2.3) sha256=00
    LOCK
  end
end
