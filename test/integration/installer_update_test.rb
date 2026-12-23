# frozen_string_literal: true

require "installer_sandbox"

# Runs install.sh where obentou is installed already.
class InstallerUpdateTest < Test::Unit::TestCase
  include InstallerSandbox

  RESTART = "An Obentou that is open has to be restarted to use the new version."
  SYSTEMS = { "macOS" => "Darwin", "Linux" => "Linux" }.freeze

  data(SYSTEMS)
  test "changes nothing when it is up to date" do |system|
    result = install_commit(system, old_commit)
    assert_success(result)
    assert_include result.output, "obentou #{VERSION} (#{old_commit[0, 7]}) is installed.\n"
    assert_not_include result.output, RESTART
    assert_equal "#{old_commit}\n", File.read(commit_file(system))

    before = snapshot
    fake_brew
    result = install_commit(system, old_commit)
    assert_success(result)
    assert_include result.output, "obentou #{VERSION} (#{old_commit[0, 7]}) is up to date.\n"
    assert_include result.output, "export PATH="
    assert_not_match(/installed|updated/, result.output)
    assert_equal before, snapshot
    assert_path_not_exist "#{@root}/brewed"
    assert_empty Dir.children(@temporary)
  end

  data(SYSTEMS)
  test "updates to another commit" do |system|
    install_commit(system, old_commit)
    result = install_commit(system, new_commit)
    assert_success(result)
    assert_include result.output, "obentou is updated from #{VERSION} (#{old_commit[0, 7]}) " \
                                  "to 9.10.11 (#{new_commit[0, 7]}).\n"
    assert_include result.output, RESTART
    assert_equal "#{new_commit}\n", File.read(commit_file(system))
    assert_equal "obentou 9.10.11\n", run_program(command, "--version").output
    assert_equal [File.basename(target(system))], Dir.children(File.dirname(target(system))) - %w[applications icons]
    assert_equal ["obentou"], Dir.children(File.dirname(command))
  end

  test "repairs an app of the same commit" do
    install_commit("Darwin", old_commit)
    link = "#{app}/Contents/MacOS/Obentou"
    assert_repaired("Darwin", "a broken link") { FileUtils.ln_sf("#{@root}/gone", link) }
    assert_repaired("Darwin", "no launcher") { File.delete("#{app}/Contents/MacOS/launch") }
    assert_repaired("Darwin", "no command") { File.delete(command) }
    assert_repaired("Darwin", "a program that does not start") do
      File.delete("#{app}/Contents/Resources/obentou/lib/obentou/cli.rb")
    end
    other = "#{@root}/other/ruby"
    assert_repaired("Darwin", "another Ruby", "OBENTOU_RUBY" => ruby_at("other", other))
    assert_equal other, File.readlink(link)
  end

  test "repairs a program of the same commit" do
    install_commit("Linux", old_commit)
    data = "#{@home}/.local/share"
    assert_repaired("Linux", "no entry") { File.delete("#{data}/applications/obentou.desktop") }
    assert_repaired("Linux", "no icon") { File.delete("#{data}/icons/hicolor/scalable/apps/obentou.svg") }
    assert_repaired("Linux", "another command") { File.write(command, "\nexit 0\n", mode: "a") }
    other = "#{@root}/other/ruby"
    assert_repaired("Linux", "another Ruby", "OBENTOU_RUBY" => ruby_at("other", other))
    assert_include File.read(command), other
  end

  test "is not up to date without the libraries" do
    install_commit("Darwin", old_commit)
    before = snapshot
    assert_refused(install_commit("Darwin", old_commit, "MISSING" => "SDL2"), "brew install sdl2")
    assert_equal before, snapshot

    fake_brew
    assert_repaired("Darwin", "a missing library", "MISSING" => "SDL2")
    assert_equal "install sdl2 freetype harfbuzz sdl2_image\n", File.read("#{@root}/brewed")
  end

  test "installs without knowing the commit" do
    assert_include install("Linux").output, "obentou #{VERSION} is installed.\n"
    assert_path_not_exist commit_file("Linux")
    assert_include install("Linux").output, "obentou #{VERSION} is installed again.\n"
    assert_include install_commit("Linux", old_commit).output,
                   "obentou is updated from #{VERSION} to #{VERSION} (#{old_commit[0, 7]}).\n"
    assert_include install("Linux").output,
                   "obentou is updated from #{VERSION} (#{old_commit[0, 7]}) to #{VERSION}.\n"
    result = install("Linux", "OBENTOU_ARCHIVE" => "file://#{InstallerSandbox.archive("9.10.11")}")
    assert_include result.output, "obentou is updated from #{VERSION} to 9.10.11.\n"
    assert_path_not_exist commit_file("Linux")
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

  private

  def old_commit = InstallerSandbox.commits.keys.first
  def new_commit = InstallerSandbox.commits.keys.last

  def commit_file(system) = system == "Darwin" ? "#{app}/Contents/Resources/obentou/commit" : "#{program}/commit"

  def install_commit(system, commit, **changes)
    install(system, "OBENTOU_ARCHIVE" => "file://#{InstallerSandbox.commits.fetch(commit)}", **changes)
  end

  # Installs the same commit again, after the block did some damage.
  def assert_repaired(system, problem, **changes)
    yield if block_given?
    result = install_commit(system, old_commit, **changes)
    assert_success(result)
    assert_include result.output, "obentou #{VERSION} (#{old_commit[0, 7]}) is installed again.\n", problem
    assert_include result.output, RESTART
    assert_equal "obentou #{VERSION}\n", run_program(command, "--version").output, problem
  end
end
