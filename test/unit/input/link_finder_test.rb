# frozen_string_literal: true

require "test_helper"

class LinkFinderTest < Test::Unit::TestCase
  include TerminalHelpers

  def link_at(text, x)
    terminal = build_terminal(cols: 60, rows: 2)
    terminal.feed(text)
    Obentou::Input::LinkFinder.find(terminal.screen, x, 0)
  end

  test "finds plain addresses and hyperlinks" do
    assert_equal "https://example.com/a?b=1", link_at("see https://example.com/a?b=1, ok", 10)
    assert_nil link_at("see https://example.com/a?b=1, ok", 1)
    assert_equal "http://a.b", link_at("\e]8;;http://a.b\alink\e]8;;\a", 1)
  end

  test "ignores hyperlinks that would do more than open a page" do
    assert_nil link_at("\e]8;;file:///bin/sh\alink\e]8;;\a", 1)
    assert_nil link_at("\e]8;;javascript:x\alink\e]8;;\a", 1)
  end

  test "finds an address that continues on the next rows" do
    screen = wrapped_screen("see https://example.com/a/long/path ok")
    assert_equal "https://example.com/a/long/path", find(screen, 6, 0)
    assert_equal "https://example.com/a/long/path", find(screen, 2, 1)
    assert_nil find(screen, 1, 0)
    assert_nil find(screen, 17, 1)
  end

  test "finds an address that is partly in the history or below the screen" do
    screen = wrapped_screen("https://example.com/a/long/path\r\n\r\n")
    assert_equal 1, screen.history.size
    assert_equal "https://example.com/a/long/path", find(screen, 2, 0)
    screen = wrapped_screen("https://example.com/a/long/path\r\n1\r\n2\r\n3")
    screen.scroll_viewport(3)
    assert_equal "https://example.com/a/long/path", find(screen, 2, 0)
    screen = wrapped_screen("1\r\n2\r\nhttps://example.com/a/long/path")
    screen.scroll_viewport(1)
    assert_equal "https://example.com/a/long/path", find(screen, 2, 2)
  end

  test "does not join rows that are not wrapped" do
    screen = wrapped_screen("https://example.com/\r\nnext")
    assert_equal "https://example.com/", find(screen, 2, 0)
    assert_nil find(screen, 2, 1)
  end

  test "joins a limited number of rows" do
    limit = Obentou::Input::LinkFinder::JOINED_ROWS
    screen = wrapped_screen("https://a.b/#{"x" * 20 * (limit + 5)}")
    screen.scroll_viewport(screen.history.size)
    assert_equal 20 * (limit + 1), find(screen, 0, 0).length
    screen.scroll_viewport(-screen.history.size)
    assert_nil find(screen, 0, 2)
  end

  private

  def wrapped_screen(text) = build_terminal(cols: 20, rows: 3).tap { |terminal| terminal.feed(text) }.screen
  def find(screen, x, y) = Obentou::Input::LinkFinder.find(screen, x, y)
end
