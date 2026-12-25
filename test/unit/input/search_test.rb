# frozen_string_literal: true

require "test_helper"

module SearchHelpers
  include TerminalHelpers

  def terminal(text, cols: 20, rows: 3, history_limit: 1000)
    @terminal = build_terminal(cols:, rows:, history_limit:)
    @terminal.feed(text)
    @screen = @terminal.screen
    @search = Obentou::Input::Search.new(@screen)
  end

  def search(query, **)
    @search.update(query, **)
    finish
  end

  def finish
    1000.times { @search.searching? ? @search.step : break }
    assert_false @search.searching?
    @search.current
  end

  def go(direction)
    @search.public_send(direction)
    finish
  end
end

class SearchTest < Test::Unit::TestCase
  include SearchHelpers

  setup { terminal("one bento\r\ntwo Bento\r\nthree\r\nfour bento\r\nfive") }

  test "finds the last match first, and goes on in both directions" do
    assert_equal [3, 5], search("bento")
    assert_equal [1, 4], go(:previous)
    assert_equal [0, 4], go(:previous)
    assert_equal [3, 5], go(:previous), "around the top"
    assert_equal [0, 4], go(:next), "around the end"
    assert_equal [1, 4], go(:next)
  end

  test "a capital in the text makes capitals count" do
    assert_equal [1, 4], search("Bento")
    assert_equal [1, 4], go(:previous)
    assert_equal [1, 4], go(:next)
  end

  test "plain text has no special characters" do
    terminal("a.c abc (x)")
    assert_equal [0, 0], search("a.c")
    assert_equal [0, 8], search("(x")
    assert_equal [0, 4], search("a.c", regexp: true)
  end

  # Files of macOS often have an accent as a character of its own. The cells are the same.
  data("a letter" => ["caf\u00E9", "cafe\u0301", 4], "a kana" => ["\u304C", "\u304B\u3099", 2],
       "two marks" => ["\u1EBF.", "e\u0302\u0301.", 2], "a capital" => ["\u00C9t", "E\u0301t", 2])
  test "finds a character in both forms that Unicode has for it:" do |(composed, decomposed, count)|
    [composed, decomposed].product([composed, decomposed]).each do |text, query|
      terminal("x #{text} x")
      assert_equal [0, 2], search(query), query.dump
      assert_equal [[0, 2, count, :current]], @search.highlights, query.dump
    end
  end

  test "letter case counts as for other text in both forms" do
    terminal("CAF\u00C9 cafE\u0301")
    %W[caf\u00E9 cafe\u0301].each do |query|
      assert_equal [[0, 5], [0, 0]], [search(query), go(:previous)]
      @search.update("")
    end
    assert_equal [[0, 5], [0, 0]], [search("cafE\u0301"), search("CAF\u00C9")]
  end

  # An "e" with a mark of its own is still an "e", and one character is not.
  test "a letter without a mark is found as before, and so is a regular expression" do
    terminal("x\u00E9 e\u0301")
    assert_equal [0, 3], search("e")
    assert_equal [0, 3], go(:previous)
    assert_equal [0, 1], search("\u00E9", regexp: true)
    assert_equal [0, 3], search("e\u0301", regexp: true)
  end

  test "the pattern of a plain query stays as simple as it is" do
    { "a.b" => /a\.b/i, "Ab" => /Ab/, "弁当(" => /弁当\(/i }.each do |query, pattern|
      search(query)
      used = @search.instance_variable_get(:@pattern)
      assert_equal [pattern.source, pattern.casefold?], [used.source, used.casefold?]
    end
  end

  data("a class" => ["\\S+", [4, 0]], "a property" => ["\\p{Lu}ento", [1, 4]], "a capital" => ["B\\w+", [1, 4]],
       "an end" => ["bento$", [3, 5]])
  test "searches for regular expressions" do |(pattern, position)|
    assert_equal position, search(pattern, regexp: true)
  end

  test "names of classes do not make capitals count" do
    terminal("BENTO")
    assert_equal [0, 0], search("\\Sento", regexp: true)
    assert_equal [0, 0], search("\\p{L}ento", regexp: true)
  end

  test "a capital after the name of a class counts" do
    assert_nil search("\\p{Alpha}wo BENTO", regexp: true)
    assert_equal [1, 0], search("\\p{Alpha}wo Bento", regexp: true)
  end

  test "typing more keeps the match while it still fits" do
    search("bent")
    go(:previous)
    assert_equal [1, 4], search("bento")
    assert_equal [0, 0], search("one")
    assert_equal [3, 5], search("four") && search("bento")
  end

  test "nothing to find is no match" do
    assert_nil search("sushi")
    assert_nil search("")
    assert_nil go(:next)
    assert_empty @search.highlights
  end

  test "skips empty matches" do
    assert_nil search("x*", regexp: true)
    assert_empty @search.highlights
    assert_equal [4, 0], search("f*", regexp: true)
  end

  test "highlights only what is visible" do
    search("e")
    assert_equal [[0, 3, 1, :match], [0, 4, 1, :match], [1, 6, 1, :match], [2, 3, 1, :current]], @search.highlights
    @screen.scroll_viewport(2)
    assert_equal [[0, 2, 1, :match], [0, 5, 1, :match], [1, 5, 1, :match], [2, 3, 1, :match], [2, 4, 1, :match]],
                 @search.highlights
  end

  test "highlights a match in wrapped rows, also when its first row is hidden" do
    terminal("x hello world\r\nlast", cols: 8, rows: 2)
    assert_equal [0, 2], search("hello world")
    assert_equal [[0, 0, 5, :current]], @search.highlights
    @screen.scroll_viewport(1)
    assert_equal [[0, 2, 6, :current], [1, 0, 5, :current]], @search.highlights
  end

  test "tells when it went around" do
    search("bento")
    assert_nil @search.around
    2.times { go(:previous) }
    assert_nil @search.around
    go(:previous)
    assert_equal :end, @search.around
    go(:next)
    assert_equal :start, @search.around
    go(:next)
    assert_nil @search.around
  end

  test "reveals a match that something covers" do
    terminal("bento\r\n#{"x\r\n" * 10}")
    search("bento")
    @screen.scroll_viewport(9)
    @search.reveal(covered: 1)
    assert_equal 9, @screen.scroll_offset
    @screen.scroll_viewport(1)
    @search.reveal(covered: 1)
    assert_equal [[0, 0, 5, :current]], @search.highlights
  end

  test "reveals a match that is not visible" do
    terminal("bento\r\n#{"x\r\n" * 50}")
    assert_equal [0, 0], search("bento")
    @search.reveal
    assert_equal [[0, 0, 5, :current]], @search.highlights
    terminal("#{"x\r\n" * 50}bento\r\n#{"x\r\n" * 50}")
    search("bento")
    @search.reveal
    assert_equal [[1, 0, 5, :current]], @search.highlights
    offset = @screen.scroll_offset
    @search.reveal
    assert_equal offset, @screen.scroll_offset
  end

  test "a match stays on its text while there is new output" do
    assert_equal [3, 5], search("bento")
    @terminal.feed("\r\nsix\r\nseven bento")
    assert_equal [6, 6], go(:next)
    assert_equal [3, 5], go(:previous)
  end

  test "reports a pattern that is no regular expression" do
    assert_nil search("[a", regexp: true)
    assert_match(/\Apremature end/, @search.error)
    assert_not_include @search.error, "/"
    assert_empty @search.highlights
    search("a", regexp: true)
    assert_nil @search.error
  end

  test "gives up a pattern that takes too long" do
    terminal("#{"a" * 60}!", cols: 100)
    time = clock { search("((a|aa)+)\\1?\\2?$", regexp: true) }
    assert_operator time, :<, 0.5
    assert_match(/too long/, @search.error)
    assert_empty @search.highlights
  end

  data("plain text" => ["a", false], "a regular expression" => ["a", true])
  test "a line with many thousand matches is no reason to give up:" do |(query, regexp)|
    terminal("a" * 80_000, cols: 200, rows: 50)
    assert_equal [399, 199], search(query, regexp:)
    assert_equal 50 * 200, @search.highlights.size
    assert_equal [399, 198], go(:previous)
    assert_equal [399, 199], go(:next)
    assert_equal [0, 0], go(:next)
    assert_nil @search.error
  end

  test "plain text has no limit of time" do
    search("a")
    assert_nil @search.instance_variable_get(:@pattern).timeout
    search("a", regexp: true)
    assert_not_nil @search.instance_variable_get(:@pattern).timeout
  end

  # Reading this again from every property would take many seconds.
  test "a long pattern of properties without an end is read quickly" do
    seconds = clock { @search.update("\\P{" * 60_000, regexp: true) }
    assert_not_nil @search.error
    assert_operator seconds, :<, 1
  end

  test "a long search is done in short steps" do
    terminal("bento\r\n#{"some words on a line\r\n" * 20_000}", cols: 80, history_limit: 100_000)
    @search.update("bento")
    longest = steps = 0
    while @search.searching?
      longest = [longest, clock { @search.step(budget: 0.002) }].max
      steps += 1
    end
    assert_equal [0, 0], @search.current
    assert_operator steps, :>, 3
    assert_operator longest, :<, 0.1
  end

  test "a line that fills the history is searched too" do
    terminal("bento#{"x" * 50_000}bento", cols: 10, history_limit: 100_000)
    assert_equal [5000, 5], search("bento")
    assert_equal [0, 0], go(:previous)
    assert_equal [[2, 5, 5, :match]], @search.highlights
  end

  test "survives a history that goes away, and a new width" do
    search("bento")
    go(:previous)
    @search.previous
    @screen.clear_history
    assert_equal [3, 5], finish
    @terminal.resize(7, 3)
    assert_nil @search.current
    assert_not_empty @search.highlights
    assert_not_nil go(:previous)
  end

  test "belongs to one screen" do
    assert_true @search.on?(@screen)
    @terminal.feed("\e[?1049h")
    assert_false @search.on?(@terminal.screen)
  end

  private

  def clock
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  end
end

# What the search does without a key, since programs and the window change the text.
class SearchByItselfTest < Test::Unit::TestCase
  include SearchHelpers

  test "looks again when the width is another" do
    terminal("one two\r\nthree two\r\n", rows: 5)
    assert_equal [1, 6], search("two")
    @terminal.resize(30, 5)
    assert_true @search.searching?
    assert_equal [1, 6], finish
    @terminal.resize(8, 5)
    assert_equal [[0, 4, 3, :match], [1, 6, 2, :current], [2, 0, 1, :current]], @search.highlights
    assert_equal [1, 6], finish
  end

  test "a match that comes later becomes the current one" do
    terminal("one\r\n", rows: 5)
    assert_nil search("two")
    assert_empty @search.highlights
    @terminal.feed("two two\r\n")
    assert_equal [[1, 0, 3, :match], [1, 4, 3, :current]], @search.highlights
    @terminal.feed("two")
    assert_equal [[1, 0, 3, :match], [1, 4, 3, :current], [2, 0, 3, :match]], @search.highlights
  end

  data("erased" => "\e[H\e[2J\e[3J", "overwritten" => "\e[1;1Hsix two\e[1;5Hten",
       "pushed out of the history" => "x\r\n" * 30)
  test "a match is no longer the current one when its text is" do |output|
    terminal("one two\r\n", rows: 5, history_limit: 10)
    assert_equal [0, 4], search("two")
    @terminal.feed(output)
    assert_empty @search.highlights
    assert_nil finish
  end

  test "after the loss of a match, the newest visible one is the current one, or else one in the history" do
    terminal("two\r\n#{"x\r\n" * 10}two\r\ntwo\r\ntwo", rows: 4)
    assert_equal [13, 0], search("two")
    @terminal.feed("\e[2K")
    assert_equal [[1, 0, 3, :match], [2, 0, 3, :current]], @search.highlights
    @terminal.feed("\e[H\e[J")
    assert_empty @search.highlights
    assert_equal [0, 0], finish
  end

  test "a search by itself does not move the view, but the next key does" do
    terminal("two\r\n#{"x\r\n" * 20}two", rows: 4)
    search("two")
    @terminal.feed("\e[2K")
    @search.highlights
    assert_equal [0, 0], finish
    @search.reveal
    assert_nil @search.around
    assert_equal 0, @screen.scroll_offset
    go(:previous)
    @search.reveal
    assert_equal 0, @screen.viewport_top
  end

  # A program can show a word and remove it again many times in a second.
  test "a history without a match is searched only once" do
    terminal("#{"some words\r\n" * 20_000}two", history_limit: 100_000)
    search("two")
    @terminal.feed("\e[2K")
    @search.highlights
    assert_true @search.searching?
    assert_nil finish
    3.times do
      @terminal.feed("\rtwo")
      assert_equal [[2, 0, 3, :current]], @search.highlights
      @terminal.feed("\e[2K")
      assert_empty @search.highlights
      assert_false @search.searching?
    end
    @terminal.feed("\rtwo#{"\r\nx" * 100}\r\ntwo")
    assert_not_nil go(:previous)
    @search.highlights
    @terminal.feed("\e[2K")
    @search.highlights
    assert_equal [20_000, 0], finish, "what came after it"
  end

  test "rows that a higher screen takes back from the history are searched again" do
    terminal("x\r\n" * 40)
    assert_nil search("two")
    @terminal.resize(20, 20)
    @search.highlights
    @terminal.feed("\e[Htwo\e[20H#{"\r\nx" * 40}\r\ntwo")
    @search.highlights
    assert_equal [81, 0], @search.current
    assert_equal [21, 0], go(:previous)
  end

  test "output does not begin the search again while there is no match" do
    terminal("some words\r\n" * 20_000)
    search("two")
    3.times do
      @terminal.feed("more words\r\n")
      assert_empty @search.highlights
      assert_false @search.searching?
    end
  end
end
