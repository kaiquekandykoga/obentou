# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "shellwords"
require "timeout"
require "tmpdir"

# A home, applications, an archive and system commands that belong to one test.
module InstallerSandbox
  ROOT = File.expand_path("..", __dir__)
  FILES = %w[lib bin examples assets README.md LICENSE].freeze
  VERSION = Obentou::VERSION
  IDENTIFIER = "io.github.kaiquekandykoga.obentou"
  RUBIES = %w[4.1 4.0 3.4 3.3].flat_map do |version|
    ["ruby#{version}", "ruby#{version.delete(".")}", "ruby.ruby#{version}"]
  end
  # Rubies that the installer finds without PATH, and that a test cannot hide.
  FIXED_RUBIES = Dir["{/opt/homebrew,/usr/local}/opt/ruby/bin/ruby", "/opt/local/bin/ruby{4,3}.?"].freeze
  MACOS = RbConfig::CONFIG["host_os"].include?("darwin")
  SHELLS = %w[sh dash].select { |name| File.executable?("/bin/#{name}") }.to_h { |name| [name, "/bin/#{name}"] }.freeze
  TIMEOUT = 20
  SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin"

  # Loaded into every Ruby that the installer starts: the libraries of this computer do not matter.
  LIBRARIES = <<~RUBY
    require "fiddle"
    Fiddle.singleton_class.prepend(Module.new do
      def dlopen(path)
        missing = File.exist?(ENV.fetch("BREWED")) ? [] : ENV.fetch("MISSING", "").split
        name = File.basename(path.to_s)[/\\A(?:lib)?([A-Za-z0-9_]+)/, 1]
        raise Fiddle::DLError, "no \#{path}" if missing.include?(name)

        begin
          super
        rescue Fiddle::DLError
          nil
        end
      end
    end)
  RUBY

  class << self
    def included(test)
      test.setup { prepare_sandbox }
      test.teardown { FileUtils.remove_entry(@root) }
    end

    # macOS examines every new script when it first runs, which takes longer than the script. Tests share what they can.
    def shared
      @shared ||= File.realpath(Dir.mktmpdir).tap do |directory|
        Test::Unit.at_exit { FileUtils.remove_entry(directory) }
        { "uname" => "echo \"$KERNEL\"", "failure" => "exit 1" }.each do |name, body|
          File.write("#{directory}/#{name}", "#!/bin/sh\n#{body}\n", perm: 0o755)
        end
      end
    end

    # The working tree without a commit. Each version is packed once.
    def archive(version = VERSION)
      path = "#{shared}/#{version}.tar.gz"
      return path if File.exist?(path)

      top = "#{shared}/#{version}/obentou-master"
      FileUtils.mkdir_p(top)
      FileUtils.cp_r(FILES.map { |name| "#{ROOT}/#{name}" }, top)
      write_version(top, version)
      system("tar", "-czf", path, "-C", File.dirname(top), "obentou-master", exception: true)
      path
    end

    # Two commits of the working tree, the second one with version 9.10.11, and their archives. As on GitHub, git packs
    # them.
    def commits
      @commits ||= begin
        repository = "#{shared}/repository"
        FileUtils.mkdir_p(repository)
        FileUtils.cp_r(FILES.map { |name| "#{ROOT}/#{name}" }, repository)
        git(repository, "init", "-q")
        { "first" => VERSION, "second" => "9.10.11" }.to_h do |name, version|
          write_version(repository, version)
          git(repository, "add", ".")
          git(repository, "commit", "-q", "-m", name)
          git(repository, "archive", "--prefix=obentou-master/", "-o", "#{shared}/#{name}.tar.gz", "HEAD")
          [git(repository, "rev-parse", "HEAD").chomp, "#{shared}/#{name}.tar.gz"]
        end
      end
    end

    private

    def write_version(directory, version)
      File.write("#{directory}/lib/obentou/version.rb", "module Obentou\n  VERSION = #{version.inspect}\nend\n")
    end

    # Without the settings of the user, or of a hook that runs these tests.
    def git(repository, *words)
      env = { "GIT_CONFIG_GLOBAL" => "/dev/null", "GIT_CONFIG_NOSYSTEM" => "1", "GIT_DIR" => nil,
              "GIT_INDEX_FILE" => nil, "GIT_WORK_TREE" => nil }
      user = %w[-c user.name=Test -c user.email=test@example.com]
      output, status = Open3.capture2e(env, "git", "-C", repository, *user, *words)
      status.success? ? output : raise(output)
    end
  end

  Result = Data.define(:status, :output, :errors)

  def prepare_sandbox
    @root = File.realpath(Dir.mktmpdir)
    @home = "#{@root}/my home"
    @applications = "#{@root}/All Applications"
    @fakes = "#{@root}/fakes"
    @temporary = "#{@root}/temporary"
    FileUtils.mkdir_p([@home, @applications, @fakes, @temporary])
    File.write("#{@fakes}/libraries.rb", LIBRARIES)
    link_fake("uname", "#{InstallerSandbox.shared}/uname")
    link_fake("ruby", RbConfig.ruby)
    link_curl
  end

  # FreeBSD has it in /usr/local/bin, which cannot be in the path: the rubies and brew of the computer are there too.
  def link_curl
    return if find_program("curl", SYSTEM_PATH)

    curl = find_program("curl", ENV.fetch("PATH"))
    link_fake("curl", curl) if curl
  end

  def find_program(name, path)
    path.split(":").map { |directory| File.expand_path(name, directory) }
        .find { |file| File.file?(file) && File.executable?(file) }
  end

  def script = File.read("#{ROOT}/install.sh")
  def app = "#{@applications}/Obentou.app"
  def program = "#{@home}/.local/share/obentou"
  def command = "#{@home}/.local/bin/obentou"
  def target(system) = system == "Darwin" ? app : program
  def path = "#{@fakes}:#{SYSTEM_PATH}"

  def install(system, shell: "/bin/sh", script: self.script, **changes)
    run_program(shell, input: script, env: {
      "KERNEL" => system,
      "OBENTOU_ARCHIVE" => "file://#{InstallerSandbox.archive}", "OBENTOU_APPLICATIONS" => @applications,
      "OBENTOU_REF" => nil, "OBENTOU_RUBY" => nil, "XDG_DATA_HOME" => nil, "BREWED" => "#{@root}/brewed",
      "RUBYLIB" => @fakes, "RUBYOPT" => "-rlibraries"
    }.merge(changes))
  end

  # Without the settings of Bundler, and never longer than TIMEOUT.
  def run_program(program, *words, input: "", env: {})
    files = %w[output errors].map { |name| "#{@root}/#{name}" }
    reading, writing = IO.pipe
    env = { "HOME" => @home, "PATH" => path, "TMPDIR" => @temporary, "RUBYOPT" => nil, "RUBYLIB" => nil }.merge(env)
    pid = Bundler.with_unbundled_env do
      Process.spawn(env, [program, program], *words,
                    in: reading, out: files[0], err: files[1], chdir: "/", pgroup: true)
    end
    reading.close
    feeder = Thread.new { feed(writing, input) }
    status = Timeout.timeout(TIMEOUT) { Process.wait2(pid).last }
    feeder.join
    Result.new(status.exitstatus, *files.map { |file| File.read(file) })
  rescue Timeout::Error
    Process.kill(:KILL, -pid)
    Process.wait(pid)
    flunk("#{program} takes too long: #{files.map { |file| File.read(file) }.join}")
  end

  def feed(pipe, input)
    pipe.write(input)
  rescue Errno::EPIPE
    nil # The program ended before it read everything.
  ensure
    pipe.close
  end

  # Never through a link: that would change the file it points to.
  def fake(name, body)
    FileUtils.rm_f("#{@fakes}/#{name}")
    File.write("#{@fakes}/#{name}", "#!/bin/sh\n#{body}\n", perm: 0o755)
  end

  def link_fake(name, file) = FileUtils.ln_sf(file, "#{@fakes}/#{name}")
  def fail_fake(name) = link_fake(name, "#{InstallerSandbox.shared}/failure")

  # Reads its input, which must not be the rest of the script.
  def fake_brew(body = ":")
    fake("brew", "cat >/dev/null\necho \"$@\" >>#{"#{@root}/brewed".shellescape}\n#{body}")
  end

  # The real Ruby, which believes to be another version.
  def old_ruby(name, version)
    File.write("#{@fakes}/version_#{name}.rb",
               "Object.send(:remove_const, :RUBY_VERSION)\nRUBY_VERSION = #{version.inspect}\n")
    fake(name, "exec #{RbConfig.ruby.shellescape} -r#{"#{@fakes}/version_#{name}.rb".shellescape} \"$@\"")
    "#{@fakes}/#{name}"
  end

  # The real Ruby, which believes that it is the program at the first place. It is there, and at the others too.
  def ruby_at(name, *places)
    places.each do |place|
      FileUtils.mkdir_p(File.dirname(place))
      FileUtils.ln_s(RbConfig.ruby, place)
    end
    File.write("#{@fakes}/place_#{name}.rb", "require 'rbconfig'\ndef RbConfig.ruby = #{places.first.inspect}\n")
    fake(name, "exec #{RbConfig.ruby.shellescape} -r#{"#{@fakes}/place_#{name}.rb".shellescape} \"$@\"")
    "#{@fakes}/#{name}"
  end

  def hide_rubies = ["ruby", *RUBIES].each { |name| fail_fake(name) }

  def omit_with_fixed_rubies
    omit("#{FIXED_RUBIES.first} is installed") if FIXED_RUBIES.any?
  end

  def replace_link(text)
    File.delete("#{app}/Contents/MacOS/Obentou")
    File.write("#{app}/Contents/MacOS/Obentou", text, perm: 0o755)
  end

  def broken_archive(problem)
    case problem
    when :missing then "#{@root}/nothing.tar.gz"
    when :half
      "#{@root}/half.tar.gz".tap { |file| File.binwrite(file, File.binread(InstallerSandbox.archive)[0, 20_000]) }
    when :other then pack("other") { |top| File.write("#{top}/README.md", "something else") }
    end
  end

  def pack(name)
    FileUtils.mkdir_p("#{@root}/packed/#{name}")
    yield "#{@root}/packed/#{name}"
    system("tar", "-czf", "#{@root}/packed.tar.gz", "-C", "#{@root}/packed", name, exception: true)
    "#{@root}/packed.tar.gz"
  end

  def snapshot
    Dir.glob("{#{@applications},#{@home}}/**/*", File::FNM_DOTMATCH).to_h do |file|
      stat = File.lstat(file)
      [file, [stat.ino, stat.size, stat.mode, (stat.mtime unless stat.directory?)]]
    end
  end

  def assert_success(result) = assert_equal(0, result.status, "#{result.output}#{result.errors}")

  def assert_refused(result, text)
    assert_equal 1, result.status, "#{result.output}#{result.errors}"
    assert_match(/^obentou: /, result.errors)
    assert_include result.errors, text
  end
end
