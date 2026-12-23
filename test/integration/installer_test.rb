# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "rbconfig"
require "shellwords"
require "timeout"
require "tmpdir"

# A home, applications, an archive and system commands that belong to one test.
module InstallerSandbox
  ROOT = File.expand_path("../..", __dir__)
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

  Result = Data.define(:status, :output, :errors)

  def script = File.read("#{ROOT}/install.sh")
  def app = "#{@applications}/Obentou.app"
  def program = "#{@home}/.local/share/obentou"
  def command = "#{@home}/.local/bin/obentou"
  def target(system) = system == "Darwin" ? app : program
  def path = "#{@fakes}:/usr/bin:/bin:/usr/sbin:/sbin"

  def install(system, shell: "/bin/sh", script: self.script, **changes)
    run_program(shell, input: script, env: {
      "KERNEL" => system,
      "OBENTOU_ARCHIVE" => "file://#{self.class.archive}", "OBENTOU_APPLICATIONS" => @applications,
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
  def fail_fake(name) = link_fake(name, "#{self.class.shared}/failure")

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
      "#{@root}/half.tar.gz".tap { |file| File.binwrite(file, File.binread(self.class.archive)[0, 20_000]) }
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
      [file, [stat.ino, stat.size, stat.mode]]
    end
  end

  def assert_success(result) = assert_equal(0, result.status, "#{result.output}#{result.errors}")

  def assert_refused(result, text)
    assert_equal 1, result.status, "#{result.output}#{result.errors}"
    assert_match(/^obentou: /, result.errors)
    assert_include result.errors, text
  end
end

# Runs install.sh as users do: through the input of a shell.
class InstallerTest < Test::Unit::TestCase
  include InstallerSandbox

  class << self
    attr_reader :shared

    # macOS examines every new script when it first runs, which takes longer than the script. Tests share what they can.
    def startup
      @shared = File.realpath(Dir.mktmpdir)
      { "uname" => "echo \"$KERNEL\"", "failure" => "exit 1" }.each do |name, body|
        File.write("#{@shared}/#{name}", "#!/bin/sh\n#{body}\n", perm: 0o755)
      end
    end

    def shutdown = FileUtils.remove_entry(@shared)

    # The working tree, packed like GitHub does. Each version is packed once.
    def archive(version = Obentou::VERSION)
      path = "#{@shared}/#{version}.tar.gz"
      return path if File.exist?(path)

      top = "#{@shared}/#{version}/obentou-master"
      FileUtils.mkdir_p(top)
      FileUtils.cp_r(InstallerSandbox::FILES.map { |name| "#{InstallerSandbox::ROOT}/#{name}" }, top)
      File.write("#{top}/lib/obentou/version.rb", "module Obentou\n  VERSION = #{version.inspect}\nend\n")
      system("tar", "-czf", path, "-C", File.dirname(top), "obentou-master", exception: true)
      path
    end
  end

  setup do
    @root = File.realpath(Dir.mktmpdir)
    @home = "#{@root}/my home"
    @applications = "#{@root}/All Applications"
    @fakes = "#{@root}/fakes"
    @temporary = "#{@root}/temporary"
    FileUtils.mkdir_p([@home, @applications, @fakes, @temporary])
    File.write("#{@fakes}/libraries.rb", LIBRARIES)
    link_fake("uname", "#{self.class.shared}/uname")
    link_fake("ruby", RbConfig.ruby)
  end

  teardown { FileUtils.remove_entry(@root) }

  data(SHELLS)
  test "installs an app on macOS" do |shell|
    result = install("Darwin", shell:)
    assert_success(result)
    assert_equal %w[Info.plist MacOS Resources], Dir.children("#{app}/Contents").sort
    assert_equal %w[Obentou launch], Dir.children("#{app}/Contents/MacOS").sort
    assert_equal File.realpath(RbConfig.ruby), File.realpath("#{app}/Contents/MacOS/Obentou")
    assert_not_include File.readlink("#{app}/Contents/MacOS/Obentou"), @fakes
    assert_equal %w[obentou obentou.icns], Dir.children("#{app}/Contents/Resources").sort
    assert_equal %w[LICENSE README.md bin examples lib], Dir.children("#{app}/Contents/Resources/obentou").sort
    assert_equal ["Obentou.app"], Dir.children(@applications)
    assert_equal "obentou #{VERSION}\n", run_program(command, "--version").output
    assert_include File.read(command), "#{app}/Contents/MacOS/Obentou"
    assert_include result.output, app
    assert_include result.output, command
    assert_empty Dir.children(@temporary)
  end

  test "describes the app" do
    install("Darwin")
    plist = File.read("#{app}/Contents/Info.plist")
    { "CFBundleIdentifier" => IDENTIFIER, "CFBundleExecutable" => "launch", "CFBundleName" => "Obentou",
      "CFBundleIconFile" => "obentou", "CFBundleShortVersionString" => VERSION,
      "CFBundleVersion" => VERSION }.each do |key, value|
      assert_match(%r{<key>#{key}</key>\s*<string>#{Regexp.escape(value)}</string>}, plist)
    end
    assert_match(%r{<key>LSArchitecturePriority</key>\s*<array>\s*<string>arm64</string>}, plist)
    assert_success(run_program("plutil", "-lint", "#{app}/Contents/Info.plist")) if MACOS
  end

  test "macOS takes Ruby for the app when it starts through the link" do
    omit("only macOS has bundles") unless MACOS
    install("Darwin")
    script = <<~RUBY
      require "fiddle"
      library = Fiddle.dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
      pointer = Fiddle::TYPE_VOIDP
      bundle = Fiddle::Function.new(library["CFBundleGetMainBundle"], [], pointer).call
      name = Fiddle::Function.new(library["CFBundleGetIdentifier"], [pointer], pointer).call(bundle)
      text = "\\0" * 100
      Fiddle::Function.new(library["CFStringGetCString"], [pointer, pointer, Fiddle::TYPE_LONG, Fiddle::TYPE_INT],
                           Fiddle::TYPE_INT).call(name, text, 100, 0x08000100)
      print text.delete("\\0")
    RUBY
    assert_equal IDENTIFIER, run_program("#{app}/Contents/MacOS/Obentou", "-e", script).output
  end

  test "the app writes what it says to a log" do
    install("Darwin")
    assert_success(run_program("#{app}/Contents/MacOS/launch", "--version"))
    assert_equal "obentou #{VERSION}\n", File.read("#{@home}/Library/Logs/obentou.log")
  end

  test "the app starts at home and with UTF-8" do
    install("Darwin")
    replace_link("#!/bin/sh\npwd\nprintf '%s\\n' \"$@\"\n")
    assert_success(run_program("#{app}/Contents/MacOS/launch", "-e", "two words"))
    assert_equal [@home, "-E", "UTF-8", "#{app}/Contents/Resources/obentou/bin/obentou", "-e", "two words"],
                 File.readlines("#{@home}/Library/Logs/obentou.log", chomp: true)
  end

  test "the app says when its Ruby is gone" do
    install("Darwin")
    FileUtils.ln_sf("#{@root}/gone", "#{app}/Contents/MacOS/Obentou")
    fake("osascript", "echo \"$@\" >#{"#{@root}/dialog".shellescape}")
    assert_equal 1, run_program("#{app}/Contents/MacOS/launch").status
    assert_match(/Ruby.*installer again/m, File.read("#{@root}/dialog"))
  end

  data(SHELLS)
  test "installs a desktop entry on Linux" do |shell|
    result = install("Linux", shell:)
    assert_success(result)
    assert_equal %w[LICENSE README.md bin examples lib], Dir.children(program).sort
    assert_equal %w[applications icons obentou], Dir.children("#{@home}/.local/share").sort
    entry = File.readlines("#{@home}/.local/share/applications/obentou.desktop", chomp: true)
    assert_equal "[Desktop Entry]", entry.first
    assert_include entry, "Exec=\"#{command}\""
    assert_include entry, "Icon=obentou"
    assert_include entry, "Terminal=false"
    assert_include entry, "Categories=System;TerminalEmulator;"
    assert_path_exist "#{@home}/.local/share/icons/hicolor/scalable/apps/obentou.svg"
    assert_equal "obentou #{VERSION}\n", run_program(command, "--version").output
    assert_empty Dir.children(@applications)
    assert_empty Dir.children(@temporary)
  end

  test "names with special characters stay whole" do
    @home = "#{@root}/it's 100% \"$HOME\" `a` \\b"
    FileUtils.mkdir_p(@home)
    assert_success(install("FreeBSD"))
    assert_equal "obentou #{VERSION}\n", run_program(command, "--version").output
    quoted = "#{@root}/it's 100%% \\\\\"\\\\$HOME\\\\\" \\\\`a\\\\` \\\\\\\\b/.local/bin/obentou"
    assert_include File.read("#{@home}/.local/share/applications/obentou.desktop"), "Exec=\"#{quoted}\"\n"
  end

  test "follows XDG_DATA_HOME" do
    assert_success(install("Linux", "XDG_DATA_HOME" => "#{@root}/data"))
    assert_path_exist "#{@root}/data/obentou/bin/obentou"
    assert_path_exist "#{@root}/data/applications/obentou.desktop"
    assert_path_not_exist "#{@home}/.local/share"
  end

  data("macOS" => "Darwin", "Linux" => "Linux")
  test "a second run updates" do |system|
    install(system)
    result = install(system, "OBENTOU_ARCHIVE" => "file://#{self.class.archive("9.10.11")}")
    assert_success(result)
    assert_equal "obentou 9.10.11\n", run_program(command, "--version").output
    assert_equal [File.basename(target(system))], Dir.children(File.dirname(target(system))) - %w[applications icons]
    assert_equal ["obentou"], Dir.children(File.dirname(command))
  end

  test "does not replace the app of somebody else" do
    FileUtils.mkdir_p("#{app}/Contents")
    File.write("#{app}/Contents/Info.plist", "<string>com.example.obentou</string>")
    assert_refused(install("Darwin"), app)
    assert_path_not_exist command
  end

  data("other files" => "notes.txt", "a git clone" => ".git/config")
  test "does not replace a directory with" do |file|
    assert_success(install("Linux")) if file.start_with?(".git")
    FileUtils.mkdir_p(File.dirname("#{program}/#{file}"))
    File.write("#{program}/#{file}", "mine")
    assert_refused(install("Linux"), program)
    assert_equal "mine", File.read("#{program}/#{file}")
  end

  data("macOS" => "Darwin", "Linux" => "Linux")
  test "does not replace the command of somebody else" do |system|
    FileUtils.mkdir_p(File.dirname(command))
    File.write(command, "#!/bin/sh\necho mine\n")
    assert_refused(install(system), command)
    assert_equal "#!/bin/sh\necho mine\n", File.read(command)
    assert_path_not_exist target(system)
  end

  data("no download" => :missing, "half an archive" => :half, "another archive" => :other)
  test "keeps the old version with" do |problem|
    install("Darwin")
    before = snapshot
    assert_refused(install("Darwin", "OBENTOU_ARCHIVE" => "file://#{broken_archive(problem)}"), "")
    assert_equal before, snapshot
    assert_empty Dir.children(@temporary)
  end

  test "keeps the old version when the new one cannot take its place" do
    install("Darwin")
    before = snapshot
    fake("mv", <<~SH)
      case "$2" in
        */Obentou.app) [ -e "$0.failed" ] || { touch "$0.failed"; exit 1; } ;;
      esac
      exec /bin/mv "$@"
    SH
    assert_refused(install("Darwin"), app)
    assert_equal before, snapshot
  end

  test "keeps the old version when the new one does not start" do
    install("Darwin")
    before = snapshot
    archive = pack("obentou-master") do |top|
      FileUtils.cp_r(FILES.map { |name| "#{ROOT}/#{name}" }, top)
      File.write("#{top}/lib/obentou/cli.rb", "raise 'broken'")
    end
    assert_refused(install("Darwin", "OBENTOU_ARCHIVE" => "file://#{archive}"), "start")
    assert_equal before, snapshot
  end

  test "downloads the version that was asked for" do
    fake("curl", "printf '%s\\n' \"$@\" >#{"#{@root}/arguments".shellescape}\nexit 22")
    install("Linux", "OBENTOU_ARCHIVE" => nil)
    assert_include File.read("#{@root}/arguments"),
                   "https://github.com/kaiquekandykoga/obentou/archive/master.tar.gz\n"
    install("Linux", "OBENTOU_ARCHIVE" => nil, "OBENTOU_REF" => "v1.2")
    assert_include File.read("#{@root}/arguments"), "https://github.com/kaiquekandykoga/obentou/archive/v1.2.tar.gz\n"
  end

  data("2.6.10" => false, "3.2.9" => false, "3.3.0" => true, "3.10.1" => true, "10.0.0" => true)
  test "compares versions of Ruby as numbers" do |fits|
    path = old_ruby("chosen", data_label)
    result = install("Linux", "OBENTOU_RUBY" => path)
    next assert_success(result) if fits

    assert_refused(result, path)
    assert_match(/3\.3 or newer/, result.errors)
    assert_path_not_exist program
  end

  test "looks for another Ruby when the first is too old" do
    hide_rubies
    old_ruby("ruby", "2.6.10")
    link_fake("ruby.ruby3.4", RbConfig.ruby)
    assert_success(install("Linux"))
  end

  test "records the path of Homebrew that survives an upgrade" do
    version = "#{@root}/Cellar/ruby/4.0.1/bin/ruby"
    stable = "#{@root}/opt/ruby/bin/ruby"
    [version, stable].each do |file|
      FileUtils.mkdir_p(File.dirname(file))
      FileUtils.ln_s(RbConfig.ruby, file)
    end
    File.write("#{@fakes}/cellar.rb", "require 'rbconfig'\ndef RbConfig.ruby = #{version.inspect}\n")
    fake("ruby", "exec #{RbConfig.ruby.shellescape} -r#{"#{@fakes}/cellar.rb".shellescape} \"$@\"")
    assert_success(install("Darwin"))
    assert_equal stable, File.readlink("#{app}/Contents/MacOS/Obentou")
  end

  test "says that Ruby is missing" do
    hide_rubies
    result = install("Linux")
    assert_refused(result, "Ruby 3.3 or newer")
    assert_path_not_exist program
  end

  test "names the command of MacPorts for Ruby" do
    omit_with_fixed_rubies
    hide_rubies
    fail_fake("port")
    assert_refused(install("Darwin"), "sudo port install ruby40")
  end

  test "points to Homebrew without a package manager" do
    omit_with_fixed_rubies
    hide_rubies
    assert_refused(install("Darwin"), "https://brew.sh")
  end

  test "installs Ruby with Homebrew" do
    omit_with_fixed_rubies
    hide_rubies
    fake_brew("ln -sf #{RbConfig.ruby.shellescape} \"$(dirname \"$0\")/ruby4.0\"")
    assert_success(install("Darwin"))
    assert_equal "install ruby\n", File.read("#{@root}/brewed")
  end

  test "installs libraries with Homebrew" do
    fake_brew
    assert_success(install("Darwin", "MISSING" => "SDL2 freetype"))
    assert_equal "install sdl2 freetype harfbuzz sdl2_image\n", File.read("#{@root}/brewed")
    assert_path_exist app
  end

  test "leaves Homebrew alone when nothing is missing" do
    fake_brew
    assert_success(install("Darwin"))
    assert_path_not_exist "#{@root}/brewed"
  end

  data(
    "MacPorts" => ["Darwin", "port", "sudo port install libsdl2 freetype harfbuzz libsdl2_image"],
    "no package manager" => ["Darwin", nil, "brew install sdl2 freetype harfbuzz sdl2_image (Homebrew is at https://brew.sh)"],
    "FreeBSD" => ["FreeBSD", nil, "sudo pkg install sdl2 freetype2 harfbuzz sdl2_image"],
    "OpenBSD" => ["OpenBSD", nil, "doas pkg_add sdl2 harfbuzz sdl2-image"],
    "NetBSD" => ["NetBSD", nil, "sudo pkgin install SDL2 freetype2 harfbuzz SDL2_image"],
    "DragonFly" => ["DragonFly", nil, "sudo pkg install sdl2 freetype2 harfbuzz"],
    "apt" => ["Linux", "apt-get", "sudo apt-get install libsdl2-2.0-0 libfreetype6 libharfbuzz0b libsdl2-image-2.0-0"]
  )
  test "names the command for libraries that are missing" do |(system, manager, advice)|
    fail_fake(manager) if manager
    result = install(system, "MISSING" => "SDL2")
    assert_refused(result, advice)
    assert_include result.errors, "SDL2"
    assert_path_not_exist target(system)
    assert_path_not_exist command
  end

  test "goes on without optional libraries" do
    result = install("FreeBSD", "MISSING" => "SDL2_image harfbuzz")
    assert_success(result)
    assert_include result.output, "HarfBuzz SDL2_image"
    assert_include result.output, "sudo pkg install sdl2 freetype2 harfbuzz sdl2_image"
  end

  test "says when a system is not supported" do
    assert_refused(install("Haiku"), "Haiku")
  end

  test "half of the script does nothing" do
    [0.25, 0.5, 0.75, 0.99].each do |part|
      install("Darwin", script: script[0, (script.size * part).to_i])
      assert_empty Dir.children(@applications) + Dir.children(@home) + Dir.children(@temporary), part.to_s
    end
  end

  test "explains PATH only when it is needed" do
    assert_include install("Linux").output, "export PATH=\"$HOME/.local/bin:$PATH\""
    assert_not_include install("Linux", "PATH" => "#{path}:#{@home}/.local/bin").output, "export PATH"
  end
end
