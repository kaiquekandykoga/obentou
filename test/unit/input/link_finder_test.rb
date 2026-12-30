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

  data(
    "a pair" => ["https://en.wikipedia.org/wiki/Ruby_(language)", "https://en.wikipedia.org/wiki/Ruby_(language)"],
    "around it" => ["(see https://a.b/c)", "https://a.b/c"],
    "both" => ["(see https://a.b/c_(d)).", "https://a.b/c_(d)"],
    "square" => ["[https://a.b/c[d]]", "https://a.b/c[d]"], "curly" => ["{https://a.b/{c}}", "https://a.b/{c}"],
    "the wrong way round" => ["https://a.b/c)(d)", "https://a.b/c)(d)"],
    "another kind" => ["https://a.b/(c]", "https://a.b/(c"]
  )
  test "keeps a closing bracket that was opened in the address" do |(text, address)|
    assert_equal address, link_at(text, 12)
  end

  data(
    "a call" => ["f(https://a.b/x),g", "https://a.b/x"], "a list" => ["[https://a.b/x],[y]", "https://a.b/x"],
    "a word" => ["(https://a.b/c)foo", "https://a.b/c"], "both" => ["(https://a.b/c_(d))_(e)", "https://a.b/c_(d)"],
    "two of them" => ["([https://a.b/c])d", "https://a.b/c"], "another kind" => ["(https://a.b/c]d)e", "https://a.b/c]d"],
    "none" => ["https://a.b/c_(d)_(e)", "https://a.b/c_(d)_(e)"], "a number" => ["(http://[::1]:3000/x)y", "http://[::1]:3000/x"],
    "a query" => ["http://h/a?b=[1]&c={2}#d", "http://h/a?b=[1]&c={2}#d"]
  )
  test "ends an address in brackets where they close" do |(text, address)|
    assert_equal address, link_at(text, 9)
    assert_nil link_at(text, text.index(address) + address.length)
  end

  data(
    "a name" => ["https://a.b/Conway's_Game", "https://a.b/Conway's_Game"], "two" => ["https://a.b/x'y'z", "https://a.b/x'y'z"],
    "signs after an s" => ["https://a.b/a's-b's/c's%20d's.e", "https://a.b/a's-b's/c's%20d's.e"],
    "another letter" => ["https://a.b/rock'n", "https://a.b/rock'n"], "a sentence" => ["https://a.b's page", "https://a.b"],
    "a comma" => ["https://a.b/c's, d", "https://a.b/c"], "a slash" => ["https://a.b/c's/ d", "https://a.b/c"],
    "quotes" => ["'https://a.b/c'd", "https://a.b/c"], "a list" => ["['https://a.b/c','https://c.d']", "https://a.b/c"],
    "a tag" => ["href='https://a.b/x'>", "https://a.b/x"], "the end" => ["https://a.b/c' d", "https://a.b/c"]
  )
  test "an apostrophe in an address:" do |(text, address)|
    assert_equal address, link_at(text, 9)
  end

  data(
    "a box" => ["│https://e.com/a│", "https://e.com/a"], "a block" => ["https://e.com/a█b", "https://e.com/a"],
    "a corner bracket" => ["「https://e.com/a」。", "https://e.com/a"],
    "an opening bracket" => ["https://e.com/a（b）", "https://e.com/a"],
    "a wide space" => ["https://e.com/a　b", "https://e.com/a"], "a comma" => ["https://e.com/a、b", "https://e.com/a"],
    "bold in Markdown" => ["**https://e.com/a**", "https://e.com/a"],
    "a star inside" => ["https://e.com/a*b", "https://e.com/a*b"],
    "a wide question mark" => ["https://e.com/a？", "https://e.com/a"],
    "Japanese" => ["https://ja.wikipedia.org/wiki/弁当", "https://ja.wikipedia.org/wiki/弁当"],
    "a repeated kanji" => ["https://e.com/佐々木！の", "https://e.com/佐々木！の"]
  )
  test "ends an address where other text begins" do |(text, address)|
    assert_equal address, link_at(text, 12)
  end

  data(
    "double" => ["see “https://e.com/a”, ok", "https://e.com/a"], "single" => ["see ‘https://e.com/a’.", "https://e.com/a"],
    "French" => ["see «https://e.com/a»", "https://e.com/a"], "an ellipsis" => ["see https://e.com/a…", "https://e.com/a"],
    "inside" => ["see https://e.com/it’s", "https://e.com/it’s"]
  )
  test "leaves out the closing quote" do |(text, address)|
    assert_equal address, link_at(text, 12)
  end

  data(
    "an escaped line feed" => ['"https://a.b/c\n"', "https://a.b/c"], "a call" => ["foo(https://a.b/c(", "https://a.b/c"],
    "two of them" => ["see https://a.b/c[(", "https://a.b/c"], "a table" => ["|https://a.b/c|", "https://a.b/c"],
    "a pair" => ["see https://a.b/c_(d)", "https://a.b/c_(d)"], "an opened one" => ["see https://a.b/(x", "https://a.b/(x"],
    "an empty pair" => ["see https://a.b/c()", "https://a.b/c()"], "a bar inside" => ["https://a.b/x?a|b", "https://a.b/x?a|b"]
  )
  test "leaves out what cannot belong to an address" do |(text, address)|
    assert_equal address, link_at(text, 12)
  end

  data("before a French quote" => ["«\u00A0https://e.com/a\u00A0»", "https://e.com/a"],
       "a narrow one" => ["see https://e.com/a\u202F!", "https://e.com/a"],
       "a thin one" => ["see https://e.com/a\u2009b", "https://e.com/a"])
  test "every kind of space ends an address" do |(text, address)|
    assert_equal address, link_at(text, 12)
  end

  test "an address needs more than its beginning" do
    assert_nil link_at("see http://... or", 6)
    assert_nil link_at("(http://)", 3)
    assert_equal "http://[::1]:80/", link_at("see http://[::1]:80/.", 6)
  end

  test "an address whose scheme only ends in ftp is no link" do
    ["sftp://a.b/c", "TFTP://a.b/c", "x+ftp://a.b/c", "(sftp://a.b/c)"].each do |text|
      assert_nil link_at(text, 9), text
    end
    assert_equal "ftp://a.b/c", link_at("弁ftp://a.b/c", 9)
    assert_equal "ftp://a.b/c", link_at("(ftp://a.b/c)", 9)
  end

  data("git" => "git+https://a.b/c", "a page" => "view-source:https://a.b/c", "a word" => "urlhttps://a.b/c")
  test "finds the address of a page after" do |text|
    assert_equal "https://a.b/c", link_at(text, 15)
  end

  data(
    "a picture that is a link" => ["[![img](https://a.b/i.png)](https://c.d/e)", %w[https://a.b/i.png https://c.d/e]],
    "a list" => ["[a](https://a.b/c_(d)),[b](ftp://c.d/é),{https://e.f}", %w[https://a.b/c_(d) ftp://c.d/é https://e.f]],
    "without a second address" => ["https://a.b/c)](d)", ["https://a.b/c)](d)"]],
    "without an opening bracket" => ["https://a.b/c)https://d.e", %w[https://a.b/c)https://d.e]],
    "an address in another one" => ["https://web.archive.org/web/2020/https://a.b/c",
                                    %w[https://web.archive.org/web/2020/https://a.b/c]],
    "one in brackets" => ["(https://a.b/?u=(https://c.d))", %w[https://a.b/?u=(https://c.d)]],
    "a bracket after one in another one" => ["https://a.b/https://c.d)", %w[https://a.b/https://c.d]],
    "a comma" => ["http://a.b,http://c.d,e", %w[http://a.b http://c.d,e]],
    "a bar" => ["http://a.b/|HTTP://c.d/é|ftp://e.f|", %w[http://a.b/ HTTP://c.d/é ftp://e.f]],
    "a semicolon" => ["http://a.b/c;d;https://e.f/;", %w[http://a.b/c;d https://e.f/]],
    "a comma in brackets" => ["[http://a.b/(c),http://d.e](https://f.g)", %w[http://a.b/(c) http://d.e https://f.g]],
    "a comma before other addresses" => ["http://a.b,file:///c http://d.e,mailto:f@g.h", %w[http://a.b http://d.e]],
    "a comma before something else" => ["http://a.b/c,d,http:e,,http://", %w[http://a.b/c,d,http:e]],
    "an address as a value" => ["https://a.b/?u=https://c.d", %w[https://a.b/?u=https://c.d]]
  )
  test "tells addresses without a space between them apart" do |(text, addresses)|
    found = []
    Obentou::Input::LinkFinder.each_address(text) do |address, from|
      assert_equal address, text.byteslice(from, address.bytesize)
      found << address
    end
    assert_equal addresses, found
  end

  test "a click finds the one of two addresses that is under the mouse" do
    text = "[![img](https://a.b/i.png)](https://c.d/e)"
    found = [24, 26, 29].map { |x| link_at(text, x) }
    assert_equal ["https://a.b/i.png", nil, "https://c.d/e"], found
  end

  test "a click finds the one of two addresses with a comma between them" do
    found = [5, 9, 10, 11, 20].map { |x| link_at("http://a.b,http://c.d", x) }
    assert_equal ["http://a.b", "http://a.b", nil, "http://c.d", "http://c.d"], found
  end

  # The time limit is far above what it needs, for slow computers.
  test "a long line of addresses takes no long time" do
    ["https://a)(", "https://é)(", "https://a", ")(", "https://a)", "(https://a", ",https://a", "|https://", ",https",
     ",", ",https://a(b", "(https://a),", "a'", "a's", "'https://a", "s", "sftp://", "(ftp://"].each do |part|
      text = "https://a#{part * 20_000}(https://b"
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      Obentou::Input::LinkFinder.each_address(text) { nil }
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2, part
    end
  end

  test "ignores hyperlinks that would do more than open a page" do
    assert_nil link_at("\e]8;;file:///bin/sh\alink\e]8;;\a", 1)
    assert_nil link_at("\e]8;;javascript:x\alink\e]8;;\a", 1)
  end

  test "ignores the addresses of repositories" do
    assert_nil link_at("ssh://git@github.com/u/r.git", 8)
    assert_nil link_at("git+ssh://h/r.git", 12)
    assert_nil link_at("git@github.com:u/r.git", 12)
  end

  test "finds an address that continues on the next rows" do
    screen = wrapped_screen("see https://example.com/a/long/path ok")
    assert_equal "https://example.com/a/long/path", find(screen, 6, 0)
    assert_equal "https://example.com/a/long/path", find(screen, 2, 1)
    assert_nil find(screen, 1, 0)
    assert_nil find(screen, 17, 1)
  end

  test "finds an address with an apostrophe where its row ends" do
    ["https://a.b/c/Conway's_Game", "https://a.b/c/d/Bob's_Game", "https://a.b/de/f/Bob's_Game"].each do |address|
      screen = wrapped_screen("#{address} ok")
      assert_equal address, find(screen, 2, 0)
      assert_equal address, find(screen, 3, 1)
      hints = Obentou::Input::Hints.new(screen).all.map { |hint| [hint.kind, hint.text] }
      assert_equal [[:link, address]], hints
    end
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

  test "leaves out the cell where a wide character did not fit" do
    screen = build_terminal(cols: 16, rows: 3).tap { |terminal| terminal.feed("https://a.b/abc弁/d e") }.screen
    [[3, 0], [15, 0], [0, 1], [1, 1], [3, 1]].each do |x, y|
      assert_equal "https://a.b/abc弁/d", find(screen, x, y), "at #{x}, #{y}"
    end
    assert_nil find(screen, 4, 1)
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

# Programs such as tmux draw every row on its own.
class LinkInPaneTest < Test::Unit::TestCase
  include TerminalHelpers

  def link_at(x, y, *rows, cols: 21, before: "\e[?1049h")
    terminal = build_terminal(cols:, rows: rows.size)
    terminal.feed(before + rows.map.with_index(1) { |row, y| "\e[#{y};1H#{row}" }.join)
    pane = Obentou::Input::Panes.of(terminal)&.area(x, y)
    Obentou::Input::LinkFinder.find(terminal.screen, x, y, pane:)
  end

  ROWS = ["http://a.b│https://cd", "/one two  │.ef/gh/ijk", "x         │/l and mor", "http://m.n│e http://o"].freeze

  test "an address goes on in the next row of its pane" do
    [[3, 0], [2, 1]].each { |x, y| assert_equal "http://a.b/one", link_at(x, y, *ROWS) }
    [[12, 0], [11, 1], [20, 1], [12, 2]].each { |x, y| assert_equal "https://cd.ef/gh/ijk/l", link_at(x, y, *ROWS) }
    assert_equal "http://m.n", link_at(1, 3, *ROWS)
    assert_equal "http://o", link_at(20, 3, *ROWS)
    [[6, 1], [0, 2], [14, 2], [10, 1]].each { |x, y| assert_nil link_at(x, y, *ROWS) }
  end

  test "an address ends in a row that is not filled, and before a blank" do
    assert_equal "http://a.b/", link_at(3, 0, "http://a.b/ │", "c           │", "            │", cols: 14)
    assert_equal "http://a.b/", link_at(3, 0, "http://a.b/│", " c         │", "           │", cols: 14)
  end

  test "an address goes on over the whole screen only while it is the alternate one" do
    rows = ["see http://a.b", "/c d", "", ""]
    assert_equal "http://a.b/c", link_at(6, 0, *rows, cols: 14)
    assert_equal "http://a.b", link_at(6, 0, *rows, cols: 14, before: "")
  end

  test "a hyperlink is found in a pane" do
    row = "ab  │\e]8;;http://a.b\alink\e]8;;\a"
    assert_equal "http://a.b", link_at(6, 1, row, row, row)
    assert_nil link_at(1, 1, row, row, row)
  end

  test "an address has only so many rows in each direction" do
    assert_equal 330, link_at(1, 0, "http://a.b", *["x" * 10] * 50, cols: 10).length
  end
end
