# frozen_string_literal: true

require "test_helper"

class SearchDialogTest < Test::Unit::TestCase
  include TerminalHelpers

  def search(query, text, **)
    @terminal = build_terminal(cols: 40, rows: 4, history_limit: 100)
    @terminal.feed(text)
    @screen = @terminal.screen
    @dialog = Obentou::Input::SearchDialog.new(@terminal)
    @dialog.text(query)
    @version = 0
    look
  end

  # What the main loop does: it goes on until there is nothing to do, and draws.
  def look
    100.times { @dialog.step || @dialog.waiting? || break }
    @dialog.highlights(@version += 1)
  end

  def status = @dialog.bar[0].delete_prefix("Find: two").strip

  test "a match that comes later is the current one, and the view stays" do
    search("two", "one\r\n#{"x\r\n" * 20}")
    assert_equal "no match", status
    @screen.scroll_viewport(5)
    top = @screen.viewport_top
    @terminal.feed("\e[Htwo")
    assert_empty look
    assert_equal ["no match", top], [status, @screen.viewport_top]
    @screen.scroll_viewport(-5)
    assert_equal [[0, 0, 3, :current]], look
    assert_equal "", status
  end

  test "says that there is no match any more" do
    search("two", "one\r\ntwo\r\n")
    assert_equal "", status
    @terminal.feed("\e[H\e[2J")
    assert_empty look
    assert_equal "no match", status
  end

  test "goes on by itself with a new width, and only a key moves the view" do
    search("two", "two\r\n#{"x\r\n" * 20}")
    @screen.scroll_viewport(-20)
    top = @screen.viewport_top
    @terminal.resize(30, 4)
    assert_equal "looking...", status
    look
    assert_equal [[0, 0], "", top], [@dialog.current, status, @screen.viewport_top]
    @dialog.key(Obentou::Input::KeyPress.parse("return"))
    assert_equal [[0, 0, 3, :current]], look
  end

  test "highlights are kept after they have found the current match" do
    search("two", "one")
    @terminal.feed("\r\ntwo")
    assert_same look, @dialog.highlights(@version)
  end
end
