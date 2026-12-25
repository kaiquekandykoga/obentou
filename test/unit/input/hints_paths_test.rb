# frozen_string_literal: true

require "test_helper"

class HintsPathsTest < Test::Unit::TestCase
  include TerminalHelpers

  def hints(text, cols: 100, rows: 4)
    terminal = build_terminal(cols:, rows:)
    terminal.feed(text)
    Obentou::Input::Hints.new(terminal.screen).all
  end

  def found(text) = hints(text).map { |hint| [hint.kind, hint.text] }

  def assert_paths(paths, text)
    assert_equal paths.map { |path| [:path, path] }, found(text)
  end

  data(
    "a user" => ["git clone git@github.com:user/repo.git.", ["git@github.com:user/repo.git"]],
    "no slash" => ["git@host:repo.git, me@host:x.gitx me@host:x", ["git@host:repo.git"]],
    "a number" => ["me@10.0.0.1:dir/x (a-b@c_d.e:f/g)", ["me@10.0.0.1:dir/x", "a-b@c_d.e:f/g"]],
    "a sign before it" => ["url=git@h.i:u/r 'git@h.i:v/r'", ["git@h.i:u/r", "git@h.i:v/r"]],
    "a change" => ["+git@h.i:u/r.git", ["git@h.i:u/r.git"]],
    "a prompt" => ["me@host:~/src$ ls", ["~/src"]], "a root" => ["me@host:/etc/passwd", ["/etc/passwd"]],
    "a variable" => ["me@host:$HOME/x", ["$HOME/x"]], "two slashes" => ["me@host:a//b", []],
    "a port" => ["me@host:12 me@host: a/b", ["a/b"]], "no user" => ["host:dir/b.txt", ["dir/b.txt"]]
  )
  test "finds a repository or a file on another computer with" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "ssh" => ["git clone ssh://git@github.com/u/r.git", ["ssh://git@github.com/u/r.git"]],
    "git" => ["(git://h.i/u/r_(b)), GIT+SSH://h/x.", ["git://h.i/u/r_(b)", "GIT+SSH://h/x"]],
    "a port" => ["'ssh://me@h:22/u/r'", ["ssh://me@h:22/u/r"]], "a change" => ["+ssh://h/u/r", ["ssh://h/u/r"]],
    "a list" => ["ssh://h/a,ssh://h/b;file:///c", ["ssh://h/a", "ssh://h/b", "/c"]],
    "an address in it" => ["ssh://h/?u=https://a.b", ["ssh://h/?u=https://a.b"]],
    "a call" => ["f(ssh://h/x),g", ["ssh://h/x"]], "another scheme" => ["svn+ssh://h/x legit://h/x ssh://", []]
  )
  test "finds the whole address of a repository with" do |(text, paths)|
    assert_paths paths, text
  end

  test "the address of a repository in a link belongs to the link" do
    assert_equal [[:link, "https://a.b/?u=ssh://c/d"]], found("https://a.b/?u=ssh://c/d")
    assert_equal [[:link, "https://a.b"], [:path, "ssh://c/d"]], found("https://a.b,ssh://c/d")
  end

  data(
    "a file" => ['File "/a/my file.py", line 3', ["/a/my file.py"]],
    "a directory" => ["cd '/x y/z.txt' '/a/b c/'", ["/x y/z.txt", "/a/b c/"]],
    "other roots" => [%("~/My Docs/x" './a b/c' "../a b/c" "$X/a b/c" "${X}/a b/c"),
                      ["~/My Docs/x", "./a b/c", "../a b/c", "$X/a b/c", "${X}/a b/c"]],
    "a sign before the quote" => ["key=\"/a/b c/d\" --file='/x y/z'", ["/a/b c/d", "/x y/z"]],
    "a string in another one" => ['{\"a\":\"/x y/z\",\"b\":\"/a/b c.d\"}', ["/x y/z", "/a/b c.d"]],
    "brackets" => ["'/a (b)/c' '/a/b (1).7z'", ["/a (b)/c", "/a/b (1).7z"]],
    "programs" => ["'/A/My App.app/MacOS/x' '/L/App Support/bin/x'", ["/A/My App.app/MacOS/x", "/L/App Support/bin/x"]],
    "dots" => ["'/a/Foo v1.0 beta/c' '/a/Mr. X/c.txt' '~/.x y/z'",
               ["/a/Foo v1.0 beta/c", "/a/Mr. X/c.txt", "~/.x y/z"]],
    "a directory of programs" => ["'/a/bin/b/c d/e' '/a/robin/c d/e'", ["/a/bin/b/c d/e", "/a/robin/c d/e"]]
  )
  test "keeps the blanks of a path in quotes:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "an option" => ['"/bin/ls -l x.rb"', ["/bin/ls"]], "another path" => ['"/bin/ls /a/b.c"', ["/bin/ls", "/a/b.c"]],
    "a path from home" => ['"/bin/ls ~/b.c"', ["/bin/ls", "~/b.c"]],
    "a dot" => ['"/bin/ls ./b.c"', ["/bin/ls", "./b.c"]],
    "a variable" => ['"/bin/ls $X/b.c"', ["/bin/ls", "$X/b.c"]], "another one" => ['"/a/b & c.d"', ["/a/b"]],
    "a name" => ['"/usr/bin/env ruby"', ["/usr/bin/env"]], "a version" => ['"/usr/bin/x 3.11"', ["/usr/bin/x"]],
    "a program" => [%("/usr/bin/env ruby lib/a.rb" '/bin/sh script.sh' "/sbin/x a/b"),
                    ["/usr/bin/env", "lib/a.rb", "/bin/sh", "/sbin/x", "a/b"]],
    "a program of a project" => ['"./node_modules/.bin/jest src/a.test.js" "~/bin/x a/b"',
                                 ["./node_modules/.bin/jest", "src/a.test.js", "~/bin/x", "a/b"]],
    "a script" => ['"./run.sh lib/a.rb" "/a/b.rb is no c/d"', ["./run.sh", "lib/a.rb", "/a/b.rb", "c/d"]],
    "a message" => [%('/a/b.rb: not found in c.rb' "/a/b: no c.rb"), ["/a/b.rb", "/a/b"]],
    "a comma" => ['"/a/b, c/d"', ["/a/b", "c/d"]],
    "two blanks" => ['"/a/b  c.d"', ["/a/b"]], "a blank at the end" => ['"/a/b.c "', ["/a/b.c"]],
    "no root" => ['"ruby lib/a.rb"', ["lib/a.rb"]], "a list" => ['"/a b/c:/d/e:$PATH"', ["/a", "b/c", "/d/e"]],
    "signs of a shell" => ['"/a b/c;d" "/e f/g|h" "/i j/*"', ["/a", "b/c", "/e", "f/g", "/i", "j/"]],
    "two slashes" => ['"/a b//c"', ["/a"]], "an address" => ['"/a b/x://c"', ["/a", "b/x"]]
  )
  test "a command in quotes is no path with blanks:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "apostrophes" => ["Can't open /a/b isn't it", ["/a/b"]],
    "a letter before" => ["x'/a b/c'", ["/a", "b/c"]], "a letter after" => ["'/a b/c'd", ["/a", "b/c"]],
    "another quote" => [%('/a b/c"), ["/a", "b/c"]], "another quote in it" => [%("/a b'c/d"), ["/a", "c/d"]],
    "no quote after it" => ['"/a b/c', ["/a", "b/c"]], "no blank" => ["'/a/b' \"c/d\"", ["/a/b", "c/d"]]
  )
  test "quotes are not around a path with blanks:" do |(text, paths)|
    assert_paths paths, text
  end

  test "the label of a path in quotes is after the quote" do
    assert_equal [6, 23], hints('File "/a/my file.py", "/弁 当/x"').map(&:column)
    assert_equal ["/a/my file.py"], hints('File "/a/my file.py"', cols: 12).map(&:text)
  end

  data(
    "a command" => ["$(pwd)/x/y `pwd`/x/y `$(a)`/x/y", []], "a line" => ["$(pwd)/x/y.rb:12", []],
    "a hash" => ["$(pwd)/x/7e2562d5e", []], "other letters" => ["`é`/弁/y", []],
    "stars" => ["/a/*/b lib/**/x.rb **/*.rb", ["/a/", "lib/"]], "a question mark" => ["/a/b?/c", ["/a/b"]],
    "other stars" => ["**/x.rb* */y.rb** a**/b** /a/**/b** (a)*/b* é*/b* ****/b****", ["/a/"]],
    "stars before more" => ["*/a/*.rb **/b/**/c **/d**e", []], "a renamed file" => ["lib/{foo => bar}/x.rb", ["lib/"]]
  )
  test "finds no path that is only the end of one, after" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "backticks" => ["see `/a/b` or (`/c/d`)", ["/a/b", "/c/d"]], "brackets" => ["(/a/b) {/c/d}", ["/a/b", "/c/d"]],
    "colons" => ["error:/a/b.c:12 /a/b:/c/d", ["/a/b.c:12", "/a/b", "/c/d"]],
    "a backtick at the beginning" => ["`/a/b`", ["/a/b"]], "an option" => ["-I/usr/include", ["/usr/include"]],
    "stars of Markdown" => ["**/etc/hosts** (*/a/b.c:12*). ***/弁/d***, é **/e/f.**",
                            ["/etc/hosts", "/a/b.c:12", "/弁/d", "/e/f"]],
    "closed brackets" => ["app/(auth)/x.ts foo/{a,b}/c ${X}/y", ["app/(auth)/x.ts", "foo/{a,b}/c", "${X}/y"]]
  )
  test "finds a path that begins after" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "directories" => ["/data/year=2024/month=01/part-0.parquet", ["/data/year=2024/month=01/part-0.parquet"]],
    "a relative path" => ["s3a/x=1/y=2/z.csv", ["s3a/x=1/y=2/z.csv"]],
    "the end" => ["/data/year=2024", ["/data/year=2024"]],
    "options" => ["--prefix=/opt/x PATH=/usr/bin A=b/c --out=x/y", ["/opt/x", "/usr/bin", "b/c", "x/y"]],
    "both" => ["--out=x/y=1/z", ["x/y=1/z"]], "no name before it" => ["/a/=x", ["/a/"]],
    "another path" => ["/a/b=/c/d /e/f=~/g /h/i=../j /k/l=$X/m",
                       ["/a/b", "/c/d", "/e/f", "~/g", "/h/i", "../j", "/k/l", "$X/m"]],
    "nothing after it" => ["a/b= a/c==d", ["a/b", "a/c"]]
  )
  test "an equals sign after the first slash of a path:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "HTML" => ["<div>b</div><br/></body></html>", []], "XML" => ["</dc:title><a-b_c.d1/><é/>", []],
    "headers" => ["<sys/types.h> </usr/include/stdio.h> <a/b.h>", ["sys/types.h", "/usr/include/stdio.h", "a/b.h"]],
    "values" => ['<a href="/x/y">a/b</a><script src="/js/app.js"/>', ["/x/y", "a/b", "/js/app.js"]],
    "no tag" => ["</1/a> </a <b/ /c>", ["/1/a", "/a", "b/", "/c"]]
  )
  test "finds no path in the tags of" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "a name" => ["file:///a/Bob's%20x.txt", ["/a/Bob's x.txt"]],
    "quotes" => ["'file:///a/b','file:///c's'", ["/a/b", "/c"]],
    "a sentence" => ["file:///a/b's page, file:///c's.", ["/a/b", "/c"]],
    "a bracket" => ["file:///a_(b's_c)", ["/a_(b's_c)"]]
  )
  test "an apostrophe in the address of a file:" do |(text, paths)|
    assert_paths paths, text
  end

  # The time limit is far above what it needs, for slow computers.
  test "long lines of the signs in paths take no long time" do
    letters = "a" * 60_000
    blanks = "a " * 30_000
    ["a@", "a@b:", "--a", "-a.", "a@b:%a", "a@b:c/", "a@b:c/(", "a@b:(", "a@#{letters}", "a@b:#{letters}", letters,
     "ssh://", "ssh://a)(", "(ssh://a", ",ssh://a", "git+", "\"/a ", "'/a b", "\\\"/ ", "\"${a}/", "'", "\"/#{blanks}",
     ")/a", "`/", "a`/a/", "*/", " */a*", "**/#{letters}", "/a#{"*" * 59_000}",
     "\"/bin/a b\"", "\"/x#{"/bin" * 14_000} a\"", "\"/x#{"/bin/a" * 9000} a\"", "\"/a b#{".a" * 29_000}\"",
     "\"/#{"a," * 29_000} b\"", "a/b=", "/=", "a=", "=a/", "a/#{"a=" * 30_000}", "</a", "<a/", "<a:", "</#{letters}",
     "file:///a'b", "a's", "file:///a's", "'file://", "https://a's"].each do |part|
      terminal = build_terminal(cols: 1000, rows: 62)
      terminal.feed(part * [60_000 / part.length, 1].max)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      Obentou::Input::Hints.new(terminal.screen)
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2, part[0, 20]
    end
  end
end
