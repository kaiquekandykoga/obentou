# frozen_string_literal: true

require "test_helper"

class HintsTest < Test::Unit::TestCase
  include TerminalHelpers

  Hints = Obentou::Input::Hints
  LUNCH = Obentou::LocalHost.new { "Lunch.local" }

  def hints(text, cols: 80, rows: 6, patterns: [], scroll: 0, local_host: LUNCH, **)
    @terminal = build_terminal(cols:, rows:, **)
    @terminal.feed(text)
    @terminal.screen.scroll_viewport(scroll)
    Hints.new(@terminal.screen, patterns:, local_host:)
  end

  def found(text, **) = hints(text, **).all.map { |hint| [hint.kind, hint.text] }

  data(
    "an address" => ["see https://e.com/a_(b), ok", [[:link, "https://e.com/a_(b)"]]],
    "a hyperlink" => ["\e]8;;https://e.com/x\amy link\e]8;;\a", [[:link, "https://e.com/x"]]],
    "a hyperlink with its address" => ["\e]8;;https://e.com/x\ahttps://e.com\e]8;;\a", [[:link, "https://e.com/x"]]],
    "an unsafe hyperlink" => ["\e]8;;javascript:x\aclick\e]8;;\a", []],
    "an absolute path" => ["in /usr/lib/x.rb.", [[:path, "/usr/lib/x.rb"]]],
    "a path from home" => ["(~/notes/a-b.md)", [[:path, "~/notes/a-b.md"]]],
    "a relative path" => ["lib/obentou/app.rb:12:in 'x'", [[:path, "lib/obentou/app.rb:12"]]],
    "a line and a column" => ["./a.rb:12:5: C: x", [[:path, "./a.rb:12:5"]]],
    "a file with a line" => ["Gemfile.lock:7 x", [[:path, "Gemfile.lock:7"]]],
    "a path of an option" => ["--file=/etc/hosts", [[:path, "/etc/hosts"]]],
    "a path with other letters" => ["\"弁当/é.txt\"", [[:path, "弁当/é.txt"]]],
    "a path that begins with a variable" => ["cat $HOME/.zshrc", [[:path, "$HOME/.zshrc"]]],
    "a path that begins with a variable in braces" => ["ls ${HOME}/x", [[:path, "${HOME}/x"]]],
    "variables in a path" => ["/home/$USER/${dir_2}s/$x.rb:3:1.", [[:path, "/home/$USER/${dir_2}s/$x.rb:3:1"]]],
    "a path between variables" => ["PATH=$HOME/bin:$PATH", [[:path, "$HOME/bin"]]],
    "a variable that is no path" => ["$HOME ${HOME} $5 $ $$ ${} ${HOME $", []],
    "a price" => ["$5/month", [[:path, "5/month"]]],
    "a directory" => ["../lib/ x", [[:path, "../lib/"]]],
    "no path" => ["1/2 / 12/23/2026 // a / b 12:30", []],
    "a hash" => ["commit 7e2562d5e, (6de03a3)", [[:hash, "7e2562d5e"], [:hash, "6de03a3"]]],
    "a long hash" => ["#{"a" * 39}1", [[:hash, "#{"a" * 39}1"]]],
    "a range of hashes" => ["7e2562d..6de03a3", [[:hash, "7e2562d"], [:hash, "6de03a3"]]],
    "no hash" => ["defaced 12345678 7e2562 7E2562D x7e2562d 7e2562d5-6de0-11ee", []],
    "addresses of computers" => ["127.0.0.1:80 and 10.0.0.255.", [[:ip, "127.0.0.1:80"], [:ip, "10.0.0.255"]]],
    "no address of a computer" => ["1.2.3.256 1.2.3.4.5 1.2.3 0127.0.0.1", []],
    "two addresses without a space" => ["[![i](https://a.b/i.png)](https://c.d/e)",
                                        [[:link, "https://a.b/i.png"], [:link, "https://c.d/e"]]]
  )
  test "finds" do |(text, expected)|
    assert_equal expected, found(text)
  end

  data(
    "a file" => ["see file:///etc/hosts.", ["/etc/hosts"]], "a line" => ["file:///a/b.rb:12:in", ["/a/b.rb:12"]],
    "a line and a column" => ["(file:///a/b.rb:12:3)", ["/a/b.rb:12:3"]],
    "this computer" => ["FILE://LocalHost/x", ["/x"]], "another computer" => ["file://host/x/7e2562d5e", []],
    "another computer with a number" => ["file://10.0.0.1/x file://[::1]/x", []],
    "a space" => ["file:///a%20b/%E5%BC%81.txt", ["/a b/弁.txt"]], "other letters" => ["file:///弁/é%", ["/弁/é%"]],
    "bytes that are no text" => ["file:///a%FFb", []], "a control character" => ["file:///a%0Ab file:///%C2%85", []],
    "brackets" => ["[a](file:///a_(b)),[c](file:///d)", ["/a_(b)", "/d"]], "in quotes" => ["'file:///a','b'", ["/a"]],
    "a part of a page" => ["file:///a/b.html#top file:///c?", ["/a/b.html", "/c"]],
    "bold in Markdown" => ["**file:///a**", ["/a"]], "nothing" => ["file:/// file:// profile:///a", []],
    "the name of this computer" => ["file://lunch.local/a file://LUNCH/b:3 file://lunches/c", ["/a", "/b:3"]],
    "two files" => ["file:///a,file:///b|file:///c,d", ["/a", "/b", "/c,d"]]
  )
  test "finds the path in the address of" do |(text, paths)|
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  data(
    "an empty host" => ["file:///a%20b/%E5%BC%81.txt", "/a b/弁.txt"], "a line" => ["file:///a/b.rb:12", "/a/b.rb:12"],
    "this computer" => ["file://lunch.local/etc/hosts", "/etc/hosts"], "capitals" => ["FILE://LUNCH/x", "/x"],
    "a part of a page" => ["file:///a/b.html#top", "/a/b.html"],
    "signs that end an address in a text" => ["file:///a:b/it's (1", "/a:b/it's (1"],
    "a sign at the end" => ["file:///a/Help!", "/a/Help!"]
  )
  test "finds the file of a hyperlink with" do |(link, path)|
    assert_equal [[:path, path]], found("\e]8;;#{link}\aa name\e]8;;\a")
  end

  data("another computer" => "file://dinner/x", "no file" => "file:///", "only a host" => "file://lunch",
       "bytes that are no text" => "file:///a%FFb", "a control character" => "file:///a%0Ab",
       "another scheme" => "x-file:///a")
  test "finds no file of a hyperlink with" do |link|
    assert_empty found("\e]8;;#{link}\aname\e]8;;\a")
    assert_equal [[:path, "a/b"]], found("\e]8;;#{link}\aa/b\e]8;;\a")
  end

  test "a hyperlink to a file has one hint, also when its text is a path" do
    hints = hints("in \e]8;;file://lunch/x/a%20b.c\a./a/b.c:12\e]8;;\a: \e]8;;file:///y\afile:///y\e]8;;\a")
    found = hints.all.map { |hint| [hint.kind, hint.text, hint.column] }
    assert_equal [[:path, "/x/a b.c", 3], [:path, "/y", 15]], found
  end

  test "knows the name of this computer without being told" do
    screen = build_terminal(cols: 200, rows: 2).tap do |terminal|
      terminal.feed("file://#{Etc.uname[:nodename].upcase}/etc/hosts")
    end.screen
    assert_equal ["/etc/hosts"], Hints.new(screen).all.map(&:text)
  end

  test "the label of a file is at its address, and nothing else is found in it" do
    hints = hints("see file:///a%20b/7e2562d5e x/y")
    assert_equal ["/a b/7e2562d5e", "x/y"], hints.all.map(&:text)
    assert_equal [4, 28], hints.all.map(&:column)
  end

  data(
    "short ones" => ["fe80::1 2001:db8::1, ::1.", %w[fe80::1 2001:db8::1 ::1]],
    "a network" => ["fe80::ab1/64", %w[fe80::ab1]],
    "a zone" => ["fe80::1%lo0 fe80::2%eth0.100.", %w[fe80::1%lo0 fe80::2%eth0.100]],
    "a port" => ["[::1]:8080 [fe80::1%en0]:22,", %w[[::1]:8080 [fe80::1%en0]:22]],
    "brackets" => ["[::1] (::2)", %w[::1 ::2]], "every address" => ["[::]:80 [::] ::", %w[[::]:80]],
    "a long one" => ["2001:DB8:0:0:8:800:200C:417A", %w[2001:DB8:0:0:8:800:200C:417A]],
    "an old one in it" => ["::ffff:192.0.2.1 64:ff9b::1.2.3.4", %w[::ffff:192.0.2.1 64:ff9b::1.2.3.4]],
    "before a colon" => ["ping: fe80::1: no", %w[fe80::1]], "the end" => ["2001:db8::", %w[2001:db8::]],
    "a time" => ["12:30:45 2026-12-25T12:30:45", []],
    "the address of a card" => ["aa:bb:cc:dd:ee:ff 00:11:22:33:44:55", []],
    "names" => ["std::abc a::b dead::beef std::a1 ::File a::b::c1", []], "no number" => [":: ::: : 1: 1::2::3", []],
    "the place in a file" => ["foo.c:12:3", nil],
    "too much" => ["1:2:3:4:5:6:7:8:9 1:2:3:4:5:6:7::8 12345::1 ::1g", []],
    "a wrong old one" => ["::1.2.3 ::1.2.3.256", []]
  )
  test "finds addresses of version 6:" do |(text, addresses)|
    next assert_equal([[:path, text]], found(text)) unless addresses

    assert_equal addresses.map { |address| [:ip, address] }, found(text)
  end

  test "finds a file and a page without a space between them" do
    assert_equal [[:link, "http://a.b"], [:path, "/c"]], found("http://a.b,file:///c")
    assert_equal [[:path, "/c"], [:link, "http://a.b"]], found("file:///c;http://a.b")
  end

  test "an address of version 6 in a link belongs to the link" do
    assert_equal [[:link, "http://[::1]:80/a"]], found("http://[::1]:80/a")
  end

  data(
    "a directory" => ["cc -I/usr/include -L/usr/local/lib", ["/usr/include", "/usr/local/lib"]],
    "others" => ["-I../a -I./b -I~/c -L$HOME/d -L${X}/e", ["../a", "./b", "~/c", "$HOME/d", "${X}/e"]],
    "a line" => ["-r/a/b.rb:12", ["/a/b.rb:12"]], "after a sign" => ["CFLAGS=-I/a", ["/a"]],
    "no option" => ["./-I/x my-I/x -Ia/b --I/x -II/x", ["./-I/x", "my-I/x", "-Ia/b", "--I/x", "-II/x"]]
  )
  test "leaves out the option of a compiler before" do |(text, paths)|
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  data(
    "square brackets" => ["src/[id]/page.tsx:3 x", ["src/[id]/page.tsx:3"]],
    "round ones" => ["app/(auth)/x.ts app/(auth)", ["app/(auth)/x.ts", "app/(auth)"]],
    "braces" => ["foo/{a,b}/c lib/{x/y,z}.rb", ["foo/{a,b}/c", "lib/{x/y,z}.rb"]],
    "two of them" => ["app/[[...slug]]/(.)p/@m", ["app/[[...slug]]/(.)p/@m"]],
    "a variable in them" => ["a/{$b,${c}}/d", ["a/{$b,${c}}/d"]],
    "brackets at the beginning" => ["[id]/page.tsx (auth)/x.ts:1", ["[id]/page.tsx", "(auth)/x.ts:1"]],
    "brackets before a slash" => ["pages[old]/x", ["pages[old]/x"]],
    "a copy" => ["a/b(1).txt", ["a/b(1).txt"]], "a route" => ["GET /users/{id}.", ["/users/{id}"]],
    "some in others" => ["(a/(b)/c.d) [a/[b]] {a/{b}/c}", ["a/(b)/c.d", "a/[b]", "a/{b}/c"]]
  )
  test "brackets that are closed in a path belong to it:" do |(text, paths)|
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  data(
    "around it" => ["(a/b.c) [a/b] {c/d}", ["a/b.c", "a/b", "c/d"]], "a call" => ["open(a/b.c)", ["a/b.c"]],
    "a trace" => ["at f (/x/y.js:1:2)", ["/x/y.js:1:2"]],
    "Markdown" => ["[text](a/b.md) [a/b](c/d)", %w[a/b.md a/b c/d]],
    "a line and a column" => ["src/a.ts(12,5): err", ["src/a.ts"]],
    "a line" => ["src/a.cs(12): err src/b.cs(3). a/c[4]", ["src/a.cs", "src/b.cs", "a/c"]],
    "nothing in them" => ["a/b() a/c[]", ["a/b", "a/c"]], "open ones" => ["a/b(c a/d[ e/f}", ["a/b", "a/d", "e/f"]],
    "a command" => ["$(pwd)/bin", []], "the wrong ones" => ["a/(b]/c", ["a/", "/c"]]
  )
  test "brackets do not belong to a path:" do |(text, paths)|
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  data(
    "a blank" => ['cat ~/Library/Application\ Support/x.txt', ['~/Library/Application\ Support/x.txt']],
    "a blank before the first slash" => ['my\ dir/a.rb:12:3 b', ['my\ dir/a.rb:12:3']],
    "blanks around a sign" => ['a/B\ -\ C\ \&\ D.mp3', ['a/B\ -\ C\ \&\ D.mp3']],
    "brackets" => ['a/b\ \(copy\ 2\).txt a/\[id\]/c', ['a/b\ \(copy\ 2\).txt', 'a/\[id\]/c']],
    "a quote" => ["a/it\\'s.txt", ["a/it\\'s.txt"]], "a dollar" => ['a/\$b/c', ['a/\$b/c']]
  )
  test "keeps what is escaped for a shell in a path:" do |(text, paths)|
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  data(
    "Windows" => ['a/x\b C:\dir\c', ["a/x"]], "the end" => ["cp a/b\\", ["a/b"]], "only blanks" => ['a/b\ ', ["a/b"]],
    "a string in another one" => ['{\"a\":\"/b/c\",\"d\":\"/e.\"}\"/f\"\n', ["/b/c", "/e", "/f"]],
    "an escaped backslash" => ['a/b\\\\ c', ["a/b"]], "an expression" => ['\(a/b\) c/d\|e/f', ["a/b", "c/d", "e/f"]]
  )
  test "a backslash does not belong to a path:" do |(text, paths)|
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  test "the label of a path with brackets or blanks is at its beginning" do
    assert_equal [[0, 3, "a", :hint], [0, 14, "s", :hint]], hints('ls a/[b]/c\ d x/y').labels
  end

  test "the label of a path is not at the option before it" do
    assert_equal [[0, 5, "a", :hint]], hints("cc -I/usr/include").labels
  end

  data(
    "Node" => ["at Module._compile (node:internal/modules/cjs/loader:1228:14) node:fs/promises", []],
    "no module" => ["my-node:a/b node:/a/b node/a.js:3", ["a/b", "/a/b", "node/a.js:3"]],
    "ports" => ["80:80/tcp 53/udp 22/tcp, 80:30080/TCP 8000-8010/tcp.", []],
    "no ports" => ["lib/80/tcp 80/tcp/x 80/tcp.rb net/tcp", ["lib/80/tcp", "80/tcp/x", "80/tcp.rb", "net/tcp"]],
    "a request" => ['"GET /index.html HTTP/1.1" 200', ["/index.html"]], "versions" => ["HTTP/2 200 HTTP/1.0.", []],
    "no version" => ["HTTP/2/x a/HTTP/2 HTTP/a", ["HTTP/2/x", "a/HTTP/2", "HTTP/a"]],
    "rates" => ["12MB/s 3.4MB/s, 1.2 KB/s (10.0GiB/s) 5 it/s] 100 req/s. 1,234.5 kB/s", []],
    "no rates" => ["lib/s req/s 5 it/src 5 a/s.rb 5 a/s/b", ["lib/s", "req/s", "it/src", "a/s.rb", "a/s/b"]]
  )
  test "a slash does not make a path of" do |(text, paths)|
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  test "finds the computers before ports with a protocol" do
    assert_equal [[:ip, "0.0.0.0:80"]], found("0.0.0.0:80->80/tcp, :::80->80/tcp")
    ips = [[:ip, "127.0.0.1:3000"], [:ip, "172.17.0.2:80"]]
    assert_equal ips, found("127.0.0.1:3000->172.17.0.2:80/tcp")
  end

  data(
    "this computer" => ["Running on localhost:3000/admin.", ["localhost:3000/admin"]],
    "a name" => ["curl example.com:8080/v1/users", ["example.com:8080/v1/users"]],
    "a number" => ["10.0.0.1:3000/a/b", ["10.0.0.1:3000/a/b"]],
    "a query" => ["(localhost:80/a?b=1&c=/d#e), x=a.b-c.de:443/f_(g):",
                  ["localhost:80/a?b=1&c=/d#e", "a.b-c.de:443/f_(g)"]],
    "a file" => ["file.rb:12/x a.log:2024/01/02 x", ["file.rb:12", "/x"]],
    "no port" => ["host:/a/b PATH=/a:/b localhost:/c", ["/a/b", "/a", "/b", "/c"]]
  )
  test "finds the whole address without a scheme:" do |(text, paths)|
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  test "finds the whole address of a socket, which is no link" do
    paths = ["ws://localhost:8080/ws", "wss://example.com/socket"]
    assert_equal paths.map { |path| [:path, path] }, found("ws://localhost:8080/ws (wss://example.com/socket)")
    assert_equal [[:link, "https://a.b"], [:path, "wss://c/d"]], found("https://a.b,wss://c/d")
    assert_empty found("xws://a/b ws://")
  end

  test "long lines of colons, digits and brackets take no long time" do
    dots = "." * 9000
    ["1:", ":", "a:b:", "1::", "[1::", "file://", "file:///(", "file:///a(b", "file:///a.", "-I/", ".", "::#{dots}1",
     "::#{"1" * 9000}:", "1::%a.", "file:///a#{dots}b", "file:///%41",
     "a/(", "a/[", "a/[[", "a/([b]", "(a)", "a(b)", "((a)", "a/{a,", "{${a}", "a/\\ ", "a/\\(", "\\ ",
     "a/\\ #{dots}", "a/(#{"1" * 9000}", "a/{#{"b/," * 3000}", "a/b,", "file:///a,"].each do |part|
      text = part * (20_000 / part.length)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      hints(text, cols: 500, rows: 50)
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2, part
    end
  end

  test "patterns of the user come before the usual ones" do
    assert_equal [[:pattern, "BUG-12"], [:path, "a/b.rb"]], found("BUG-12 a/b.rb", patterns: [/BUG-\d+/, /x*/])
    assert_equal [[:pattern, "b.rb"]], found("a/b.rb", patterns: [/b\.rb/])
    link = "\e]8;;https://e.com/BUG-1\aBUG-1\e]8;;\a"
    assert_equal [[:link, "https://e.com/BUG-1"]], found(link, patterns: [/BUG-\d/])
  end

  test "tells which pattern of the user has found something" do
    patterns = [/BUG-\d+/i, /x+/]
    hints = hints("xx a/b\r\nbug-1", patterns:).all
    assert_equal [patterns[0], patterns[1], nil], hints.map(&:pattern)
  end

  test "a pattern that takes too long finds nothing" do
    assert_equal [[:path, "a/b"]], found("#{"a" * 60}! a/b", patterns: [/((a|aa)+)\1?\2?$/])
  end

  test "long lines of dollars and braces take no long time" do
    ["$" * 5000, "${" * 2500, "${#{"a" * 5000}", "$a" * 2500, "${a}" * 1250].each do |text|
      terminal = build_terminal(cols: 80, rows: 70)
      terminal.feed(text)
      passage = Obentou::Input::Passage.at(terminal.screen, 0)
      limited = Regexp.new(Hints::PATH.source, Hints::PATH.options, timeout: 0.1)
      assert_nothing_raised { passage.each_match(limited) { nil } }
    end
  end

  test "finds what is wrapped, once, and what begins above the screen" do
    text = "https://example.com/a/long/one\r\nx\r\ny"
    hints = hints(text, cols: 10, rows: 5)
    assert_equal ["https://example.com/a/long/one"], hints.all.map(&:text)
    assert_equal [[0, 0, "a", :hint]], hints.labels
    hints = hints(text, cols: 10, rows: 4, history_limit: 10)
    assert_equal ["https://example.com/a/long/one"], hints.all.map(&:text)
    assert_equal [[0, 0, "a", :hint]], hints.labels
    assert_empty hints(text, cols: 10, rows: 2, history_limit: 10).labels
    assert_empty hints("x\r\ny\r\nhttps://e.com", rows: 2, history_limit: 10, scroll: 1).labels
  end

  test "labels begin at the bottom, and the same text has the same one" do
    labels = hints("a/one b/two\r\n弁 a/one\r\nc/three").labels
    assert_equal [[2, 0, "a", :hint], [1, 3, "s", :hint], [0, 0, "s", :hint], [0, 6, "d", :hint]], labels
  end

  test "no label is the beginning of another one" do
    { 1 => 1, 9 => 1, 10 => 2, 17 => 2, 18 => 2, 81 => 2, 82 => 3, 700 => 3 }.each do |count, longest|
      labels = Hints.names(count)
      assert_equal count, labels.uniq.size
      sorted = labels.sort
      assert_empty sorted.each_cons(2).select { |one, other| other.start_with?(one) }, count
      assert_equal labels.sort_by.with_index { |label, index| [label.length, index] }, labels
      assert_match(/\A[asdfghjkl]+\z/, labels.join)
      assert_operator labels.last.length, :<=, longest
    end
    assert_empty Hints.names(0)
  end

  test "typing a label chooses its text" do
    hints = hints("a/one b/two")
    assert_nil hints.press("x")
    assert_equal "b/two", hints.press("s").text
  end

  test "typing the beginning of a label leaves the ones that fit" do
    hints = hints((1..12).map { |number| "a/#{number.to_s * 3}x" }.join(" "))
    labels = hints.labels
    first = labels.map { |label| label[2] }.find { |label| label.length == 2 }
    assert_nil hints.press(first[0])
    rest = labels.select { |label| label[2].start_with?(first[0]) }
    rest = rest.map { |row, column, label, kind| [row, column, label[1..], kind] }
    assert_equal rest, hints.labels
    assert_nil hints.press("z")
    assert_equal rest, hints.labels
    hints.back
    assert_equal labels, hints.labels
    hints.press(first[0])
    assert_equal first, hints.press(first[1].upcase).label
  end

  test "labels stay on their text" do
    hints = hints("a/one\r\nb/two", rows: 2, history_limit: 10)
    @terminal.feed("\r\nc/three")
    assert_equal [[0, 0, "a", :hint]], hints.labels
  end

  test "says when there is nothing" do
    assert_true hints("nothing here").empty?
    assert_false hints("a/b").empty?
  end
end
