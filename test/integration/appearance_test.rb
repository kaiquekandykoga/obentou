# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"

# Reads the appearance of this computer, but never changes it.
class AppearanceSourceTest < Test::Unit::TestCase
  LIMIT = 5

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def wait_until
    deadline = now + LIMIT
    sleep 0.01 until yield || now > deadline
  end

  test "reads the scheme of macOS" do
    omit("not macOS") unless Obentou::Platform.macos?
    output, = Open3.capture2e("defaults", "read", "-g", "AppleInterfaceStyle")
    appearance = Obentou::Appearance.new
    assert_equal output.strip == "Dark" ? :dark : :light, appearance.scheme
  ensure
    appearance&.close
  end

  # A setting of a program that does not exist stands for the one of the system.
  test "sees a setting that another process changes" do
    omit("not macOS") unless Obentou::Platform.macos?
    domain = "obentou.test.#{Process.pid}"
    foundation = Obentou::Native::CoreFoundation.load
    values = ["Dark", "Light", nil, "Dark"].map do |value|
      command = value ? ["write", domain, "Style", value] : ["delete", domain, "Style"]
      Open3.capture2e("defaults", *command)
      foundation.preference?("Style", "Dark", application: domain)
    end
    assert_equal [true, false, false, true], values
  ensure
    if domain
      Open3.capture2e("defaults", "delete", domain)
      FileUtils.rm_f(File.expand_path("~/Library/Preferences/#{domain}.plist"))
    end
  end

  test "a Mac that cannot be asked is no error" do
    source = Obentou::Appearance::Macos.new(-> { raise "gone" })
    assert_nothing_raised { source.look }
    assert_nil source.scheme
  end

  def portal(*command, limit: LIMIT) = Obentou::Appearance::Portal.new(command:, limit:)

  test "asks the portal without waiting for it" do
    source = portal("/bin/sh", "-c", "sleep 0.3; echo '(<<uint32 1>>,)'")
    start = now
    source.look
    assert_operator now - start, :<, 0.2
    assert_nil source.scheme
    wait_until { source.scheme }
    assert_equal :dark, source.scheme
  ensure
    source&.close
  end

  test "a missing program is no error" do
    source = portal("/nonexistent/gdbus")
    source.look
    wait_until { !source.busy? }
    assert_false source.busy?
    assert_nil source.scheme
  end

  data("silent" => "exec sleep 30", "endless" => "while :; do echo xxxxxxxxxxxxxxxxxxxx; done")
  test "stops a program that does not end" do |script|
    source = portal("/bin/sh", "-c", script, limit: 0.3)
    source.look
    wait_until { !source.busy? }
    assert_false source.busy?
    assert_nil source.scheme
    assert_raise(Errno::ECHILD) { Process.wait(-1, Process::WNOHANG) }
  end

  test "asks only once at a time, and stops when it is closed" do
    source = portal("/bin/sh", "-c", "exec sleep 30")
    2.times { source.look }
    assert_true source.busy?
    wait_until { children == 1 }
    assert_equal 1, children
    source.close
    wait_until { children.zero? }
    assert_equal 0, children
  end

  def children
    output, = Open3.capture2("ps", "-A", "-o", "ppid=", "-o", "command=")
    output.lines.count { |line| line.match?(/\A\s*#{Process.pid}\s+(?!ps)\S*sleep/) }
  end
end
