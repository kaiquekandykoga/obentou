# frozen_string_literal: true

require "test_helper"

class LocalHostTest < Test::Unit::TestCase
  def host(*names) = Obentou::LocalHost.new { names.size > 1 ? names.shift : names.first }

  data("the same" => "Lunch.local", "another letter case" => "lunch.LOCAL", "the short name" => "lunch",
       "another domain" => "lunch.example.com")
  test "knows the name of this computer:" do |name|
    assert_true host("Lunch.local").call(name)
  end

  data("another name" => "dinner", "a longer name" => "lunches.local", "a part" => "lun", "nothing" => "",
       "no first part" => ".local", "bytes that are no text" => "lunch\xFF", "other bytes" => "\xE9".b)
  test "does not take another computer for this one:" do |name|
    assert_false host("Lunch.local").call(name)
  end

  test "a full name is the one of a computer with a short name" do
    assert_true host("lunch").call("lunch.example.com")
  end

  # A network can give a Mac another name while a shell still has the old one.
  test "knows the name at the start and the one of now" do
    local = host("lunch.local", "dinner.home")
    known = %w[lunch dinner breakfast].map { |name| local.call(name) }
    assert_equal [true, true, false], known
  end

  test "a computer without a name is no other one" do
    ["", ".x"].each { |name| assert_false host("").call(name) }
  end

  test "asks the system for the name" do
    assert_true Obentou::LocalHost.new.call(Etc.uname[:nodename])
    assert_false Obentou::LocalHost.new.call("no-such-computer-of-obentou")
  end
end
