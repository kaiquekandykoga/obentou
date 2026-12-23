# frozen_string_literal: true

require "test_helper"

class RemoteControlRequestTest < Test::Unit::TestCase
  setup do
    @lines = []
    @request = Obentou::RemoteControl::Request.new("clear", {}) { |line| @lines << line }
  end

  test "is answered" do
    @request.answer("a")
    assert_equal [%({"ok":true,"result":"a"}\n)], @lines
  end

  test "is refused" do
    @request.refuse("no \xFF")
    assert_equal [%({"ok":false,"error":"no \uFFFD"}\n)], @lines
  end

  test "has only one answer" do
    @request.answer(nil)
    @request.answer(1)
    @request.refuse("late")
    assert_equal [%({"ok":true,"result":null}\n)], @lines
  end

  test "a result that JSON does not know is an error for the client" do
    @request.answer(Float::NAN)
    assert_equal 1, @lines.size
    assert_match(/\A{"ok":false,"error":"/, @lines.first)
  end
end
