# frozen_string_literal: true

require "open3"

# Bumps the version, then commits, tags and pushes it. A GitHub workflow publishes the release from the tag.
class Release
  class Error < StandardError; end

  VERSION_FILE = "lib/obentou/version.rb"

  # The whole lines that contain the version, so that no other gem of the same version changes.
  VERSION_LINES = {
    VERSION_FILE => ["  VERSION = \"%s\""],
    "Gemfile.lock" => ["    obentou (%s)", "  obentou (%s)"]
  }.freeze

  # checks: is called before anything changes, and returns whether the release may go on.
  def initialize(root, checks:, output: $stdout)
    @root = root
    @checks = checks
    @output = output
  end

  def patch = bump { |major, minor, patch| [major, minor, patch + 1] }
  def minor = bump { |major, minor, _| [major, minor + 1, 0] }
  def major = bump { |major, _, _| [major + 1, 0, 0] }

  def current
    version = current_version
    check(version)
    tag(version)
    push(version, "The tag exists")
  end

  private

  def bump
    old = current_version
    new = yield(old.split(".").map(&:to_i)).join(".")
    check(new)
    write(old, new)
    git("commit", "--quiet", "-m", "Release #{new}", "--", *VERSION_LINES.keys)
    tag(new)
    push(new, "The commit and the tag exist")
  end

  def current_version
    File.read(path(VERSION_FILE))[/^  VERSION = "(\d+\.\d+\.\d+)"$/, 1] or
      raise Error, "#{VERSION_FILE} has no version like 1.2.3"
  end

  def check(version)
    raise Error, "Releases are made from the branch master" unless git("branch", "--show-current") == "master"
    unless git("status", "--porcelain", "--untracked-files=normal").empty?
      raise Error, "The working tree is not clean: commit or stash the changes first"
    end

    git("fetch", "--quiet", "origin", "master", "--tags")
    unless git("rev-parse", "HEAD") == git("rev-parse", "refs/remotes/origin/master")
      raise Error, "master is not the same commit as origin/master: pull or push first"
    end
    raise Error, "The tag v#{version} already exists" unless git("tag", "--list", "v#{version}").empty?
    raise Error, "The checks failed: nothing was released" unless @checks.call
  end

  def write(old, new)
    contents = VERSION_LINES.to_h { |file, lines| [file, replace(file, lines, old, new)] }
    contents.each { |file, content| File.write(path(file), content) }
  end

  def replace(file, lines, old, new)
    lines.reduce(File.read(path(file))) do |content, line|
      old_line = format(line, old)
      pattern = /^#{Regexp.escape(old_line)}$/
      raise Error, "#{file} has no line \"#{old_line}\"" unless content.match?(pattern)

      content.sub(pattern, format(line, new))
    end
  end

  def tag(version)
    git("tag", "-a", "v#{version}", "-m", "obentou #{version}")
  end

  def push(version, what_exists)
    command = ["push", "--atomic", "origin", "master", "v#{version}"]
    git(*command)
    @output.puts "Released obentou #{version}: GitHub publishes it from the tag v#{version}"
  rescue Error => e
    raise Error, "#{e.message}\n#{what_exists} only here. Try again with: git #{command.join(" ")}"
  end

  def git(*arguments)
    output, errors, status = Open3.capture3("git", *arguments, chdir: @root)
    raise Error, "git #{arguments.first} failed: #{errors.strip}" unless status.success?

    output.strip
  end

  def path(file) = File.join(@root, file)
end
