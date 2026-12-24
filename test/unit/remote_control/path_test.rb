# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class RemoteControlPathTest < Test::Unit::TestCase
  def path(environment, pid = 42) = Obentou::RemoteControl.path(pid, environment:)

  test "is in the runtime directory of the user" do
    assert_equal "/run/user/501/obentou/42.sock", path({ "XDG_RUNTIME_DIR" => "/run/user/501" })
  end

  data("missing" => {}, "empty" => { "XDG_RUNTIME_DIR" => "" }, "relative" => { "XDG_RUNTIME_DIR" => "run/user" })
  test "is in a temporary directory with the number of the user when there is no runtime directory" do |environment|
    assert_equal "#{Dir.tmpdir}/obentou-#{Process.uid}/42.sock", path(environment)
  end

  test "has the number of this process" do
    assert_equal "#{Process.pid}.sock", File.basename(Obentou::RemoteControl.path)
  end

  test "touches nothing" do
    Dir.mktmpdir do |directory|
      path({ "XDG_RUNTIME_DIR" => directory })
      assert_empty Dir.children(directory)
    end
  end
end
