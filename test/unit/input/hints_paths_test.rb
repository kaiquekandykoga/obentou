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
    "stars before more" => ["*/a/*.rb **/b/**/c **/d**e", []],
    "a renamed file" => ["lib/{foo => bar}/x.rb", ["lib/bar/x.rb"]]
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

  data(
    "sftp" => ["(sftp://a.b/c), sftp://u@h:2/x.", ["sftp://a.b/c", "sftp://u@h:2/x"]],
    "a list" => ["sftp://a/b,sftp://c/d", ["sftp://a/b", "sftp://c/d"]], "others" => ["tftp://a.b/c x+ftp://a.b/c", []]
  )
  test "an address whose scheme ends in ftp is no link:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "a password" => ["postgres://u:p@h/db postgres://u:p@h:5432/db", []],
    "signs in a password" => ["postgres://u:p,q(r|s]t@h/db", []],
    "two schemes" => ["jdbc:mysql://h:3306/db?x=y", []],
    "a query" => ["mongodb+srv://u:p@c.d/x?y=z&a=/b/c#d/e", []], "some hosts" => ["mongodb://u:p@h:1,i.j:2,k:3/db", []],
    "no path before" => ["redis://localhost:6379/0 s3://bucket/key", []], "a semicolon" => ["x://h:1;a=b/c;d=/e", []],
    "brackets" => ["x://{u}:{p}@h/a (x://u:p@h/[b]/c) x://<u>:<p-w>@h/d", []],
    "a directory" => ["b/x://u:p@h/db", ["b/x"]],
    "neighbours" => ['{"a":"x://u:p@h/b","c":"/d/e"} x://u:p@h/b,/f/g x://u:p@h/b h/i', ["/d/e", "/f/g", "h/i"]],
    "Markdown" => ["[a](x://u:p@h/b)[c](d/e) |x://u:p@h/b|f/g|", ["d/e", "f/g"]], "no scheme" => ["a//b", []]
  )
  test "finds no path in an address with an unknown scheme:" do |(text, paths)|
    assert_paths paths, text
  end

  test "finds computers, hashes and links in an address with an unknown scheme" do
    assert_equal [[:ip, "10.0.0.1:80"]], found("x://u:p@10.0.0.1:80/db")
    assert_equal [[:ip, "[::1]:80"], [:hash, "7e2562d5e"]], found("x://[::1]:80/db x://h/7e2562d5e")
    assert_equal [[:link, "https://c.d/7e2562d5e"]], found("x://u:p@h/db;https://c.d/7e2562d5e")
  end

  DIGEST = "0123456789#{"abcdef" * 9}".freeze

  data(
    "a version" => ["registry.io/a/b:1.2 (a/b:3.3-slim), a/b:12a.", ["registry.io/a/b:1.2", "a/b:3.3-slim", "a/b:12a"]],
    "a digest" => ["ghcr.io/a/b@sha256:#{DIGEST}", ["ghcr.io/a/b@sha256:#{DIGEST}"]],
    "both" => ["a/b:1.2@sha256:#{DIGEST} a/b:v1@sha256:#{DIGEST}",
               ["a/b:1.2@sha256:#{DIGEST}", "a/b:v1@sha256:#{DIGEST}"]],
    "a port" => ["localhost:5000/b:1.2 10.0.0.1:5000/a/b:1.2-x", ["localhost:5000/b:1.2", "10.0.0.1:5000/a/b:1.2-x"]],
    "a sign before it" => ["image=a/b:1.2 \"image\":\"c/d:3.4\"", ["a/b:1.2", "c/d:3.4"]],
    "a colon after it" => ["a/b:1.2: Pulling", ["a/b:1.2"]],
    "only digits" => ["a/b:12 a/b:12. a/b:3-5", ["a/b:12", "a/b:12", "a/b:3"]],
    "no name" => ["1/2:3.4 1/2:3a", []]
  )
  test "keeps the tag of an image of a container:" do |(text, paths)|
    assert_equal paths, hints(text, cols: 200).map(&:text)
  end

  data("a number" => ["a/b.rb:12 x", "a/b.rb:12"], "a column" => ["a/b.rb:12:5", "a/b.rb:12:5"],
       "Ruby" => ["a/b.rb:12:in", "a/b.rb:12"], "a range" => ["a/b.rb:12-15", "a/b.rb:12"],
       "OCaml" => ["a/b.ml:12.3-5", "a/b.ml:12"], "a sentence" => ["a/b.rb:12.", "a/b.rb:12"],
       "columns" => ["a/b.c:12:5-7:", "a/b.c:12:5"], "no extension" => ["bin/a:12:in", "bin/a:12"])
  test "finds the place in a file, as before:" do |(text, path)|
    assert_paths [path], text
  end

  data(
    "a date" => ["logs/a.log:2024-01-02 12:00 x", "logs/a.log"],
    "both" => ["logs/a.log:2024-01-02T03:04:05Z x", "logs/a.log"],
    "slashes" => ["logs/a.log:2024/01/02 x", "logs/a.log"], "a time" => ["logs/a.log:12:30:45 x", "logs/a.log"],
    "no extension" => ["log/messages:2024-01-02 x", "log/messages"], "a line" => ["a.log:12:2024-01-02 x", "a.log:12"],
    "a line and a time" => ["a.log:12:12:30:45 x", "a.log:12"], "no time" => ["a.log:45:10:12 x", "a.log:45:10"],
    "a year as a line" => ["a.log:2024: x", "a.log:2024"]
  )
  test "takes no date or time for a line:" do |(text, path)|
    assert_paths [path], text
  end

  data(
    "git" => [" .../long/path/name.rb | 2 +-", []],
    "one sign" => ["…/a/b.rb …/a/b.rb:12", []], "a line" => [".../a.rb:12", []],
    "brackets" => ["(.../a/b)", []],
    "dots in it" => ["app/[...slug]/x a/.../b ./... a/...", %w[app/[...slug]/x a/.../b ./... a/...]]
  )
  test "finds nothing in a path that was shortened:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "Ruby" => ["Rakefile:12:in 'block' Gemfile:3", ["Rakefile:12", "Gemfile:3"]],
    "make" => ["make: *** [Makefile:12: all] Error 1", ["Makefile:12"]],
    "others" => ["Dockerfile:12 GNUmakefile:4 Makefile:12:3.", ["Dockerfile:12", "GNUmakefile:4", "Makefile:12:3"]],
    "no file" => ["Makefile Rakefile: Gemfile:x localhost:3000 error:12 MyMakefile:3 Makefiles:4", []]
  )
  test "knows files without an extension by their names:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "C" => ["foo.c(12): error C2065", ["foo.c"]], "C#" => ["Program.cs(12,5): error CS0103", ["Program.cs"]],
    "older ones" => ["foo.c(12) : fatal error C1083 makefile(3) : warning U4", ["foo.c", "makefile"]],
    "calls" => ["foo.bar(12) foo.bar(12). x ? foo.bar(12) : 3", []], "a condition" => ["if foo.bar(12):", []],
    "no number" => ["foo.bar(x): y foo.bar(): y foo(12): y", []]
  )
  test "finds a file before the place that a compiler writes in brackets:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "a directory" => ["rename lib/{a => b}/foo.rb (100%)", ["lib/b/foo.rb"]],
    "a file" => ["lib/{a.rb => b.rb}", ["lib/b.rb"]],
    "more of them" => ["lib/{old/deep => new}/a.rb", ["lib/new/a.rb"]],
    "a new directory" => [" lib/{ => sub}/a.rb | 2 +-", ["lib/sub/a.rb"]],
    "a directory less" => ["lib/{sub => }/a.rb {sub => }/b.rb", ["lib/a.rb", "b.rb"]],
    "the first directory" => ["{old => new}/a.rb", ["new/a.rb"]],
    "blanks and brackets" => ["app/{my x => (y) z}/a.rb", ["app/(y) z/a.rb"]],
    "the whole name" => ["src/old.rb => src/new.rb", ["src/old.rb", "src/new.rb"]],
    "a shortened one" => [".../{a => b}/c.rb", []],
    "code" => ["{a => b} x = {a => 1} f{a => b}/c {a => 1}/2", []], "a value" => ["x = {a => b/c}", ["b/c"]]
  )
  test "finds the new path of a file that git renamed:" do |(text, paths)|
    assert_paths paths, text
  end

  test "a renamed file has one label, at its beginning" do
    assert_equal [8, 36], hints(" rename lib/{7e2562d => b/c}/foo.rb x/y").map(&:column)
  end

  data(
    "both files" => ["diff --git a/lib/x.rb b/lib/x.rb", { 13 => "lib/x.rb", 24 => "lib/x.rb" }],
    "the old file" => ["--- a/lib/x.rb", { 6 => "lib/x.rb" }],
    "the new file" => ["+++ b/lib/x.rb", { 6 => "lib/x.rb" }],
    "images" => ["Binary files a/lib/x.png and b/lib/x.png differ", { 15 => "lib/x.png", 31 => "lib/x.png" }],
    "a new image" => ["Binary files /dev/null and b/x.png differ", { 13 => "/dev/null", 29 => "x.png" }],
    "the root" => ["+++ b/README.md", { 6 => "README.md" }], "no extension" => ["--- a/LICENSE", { 6 => "LICENSE" }],
    "the same letter" => ["--- a/a/b/x.rb", { 6 => "a/b/x.rb" }], "no name" => ["--- a/", { 4 => "a/" }],
    "no prefix" => ["--- lib/a/x.rb", { 4 => "lib/a/x.rb" }],
    "no header" => ["cat a/lib/x.rb +++ b/x.rb", { 4 => "a/lib/x.rb", 19 => "b/x.rb" }]
  )
  test "leaves out the prefixes in the header of a diff:" do |(text, paths)|
    assert_equal(paths, hints(text).to_h { |hint| [hint.column, hint.text] })
  end

  data(
    "a name" => ['  File "app.py", line 12, in <module>', ["app.py:12"]],
    "a root" => ['  File "/usr/lib/python3/a.py", line 12, in f', ["/usr/lib/python3/a.py:12"]],
    "blanks" => ['  File "/a b/my file.py", line 3, in f', ["/a b/my file.py:3"]],
    "wrong syntax" => ['  File "my app.py", line 3', ["my app.py:3"]],
    "no blanks before it" => ['File "a/b.py", line 3, in f', ["a/b.py:3"]],
    "no file" => ['  File "<stdin>", line 1   File "<frozen importlib._bootstrap>", line 2, in f', []],
    "no line" => ['  File "app.py", line x, File "", line 1', []]
  )
  test "finds the line in a traceback of Python:" do |(text, paths)|
    assert_paths paths, text
  end

  test "the label of a file in a traceback is after the quote" do
    assert_equal [8], hints('  File "app.py", line 12, in f').map(&:column)
  end

  data(
    "a file" => ["test_a.py::TestX::test_y FAILED", ["test_a.py"]],
    "a directory" => ["tests/test_a.py::test_y", ["tests/test_a.py"]],
    "names" => ["Foo::Bar std::vector a.b::c a.rb::C a.py:: a.py", []]
  )
  test "finds the file of a test of Python:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "latest" => ["docker.io/library/nginx:latest a/b:latest.", ["docker.io/library/nginx:latest", "a/b:latest"]],
    "a registry" => ["ghcr.io/a/b:v1.2 ghcr.io/a/b:main: x", ["ghcr.io/a/b:v1.2", "ghcr.io/a/b:main"]],
    "this computer" => ["localhost/a:dev localhost:5000/b:dev", ["localhost/a:dev", "localhost:5000/b:dev"]],
    "a port" => ["hub:5000/b:dev-1", ["hub:5000/b:dev-1"]],
    "a digest" => ["ghcr.io/a/b:main@sha256:#{DIGEST}", ["ghcr.io/a/b:main@sha256:#{DIGEST}"]],
    "files" => ["lib/a.rb:in src/a:word example.com/a.rb:warning conf.d/a:b",
                ["lib/a.rb", "src/a", "example.com/a.rb", "conf.d/a"]],
    "latest after a file" => ["lib/a.rb:latest a/b:latest/c", ["lib/a.rb", "a/b", "latest/c"]]
  )
  test "keeps a word as the tag of an image:" do |(text, paths)|
    assert_equal paths, hints(text, cols: 200).map(&:text)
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
     "file:///a'b", "a's", "file:///a's", "'file://", "https://a's",
     "a://", "://(", "://{a", "://a,", "://a,b:1", "://a,(", "://<a>:", "://#{letters}", "a://a,#{letters}", "a:1",
     "a:1/", "a/b:1.", "a/b:1-", "a/b:#{"1.a-" * 14_000}", "a/#{"a." * 29_000}", "a/b:#{"1" * 59_000}",
     "@sha256:", "a/b@sha256:1", ".../", "…/", "a.b:12:30:45", ":2024-01-02",
     "#{letters.tr("a", "s")}ftp://", "{a => ", "/{a => b}", "{a => b}/", "/{ => ", "/{#{letters}", "{a #{blanks}",
     "a.c(1", "a.c(1): e", "a.py::", "node:", "node:a/", "1,", "1.", "1 a/s", "1a", "80/tcp", "1-1", "HTTP/1.",
     "localhost:1/", "a.bc:8080/", "a.", "a.bc:", "a.bc:8080/a.", "a.bc:8080/#{"." * 59_000}a", "ws://", "  File \"",
     "  File \"a\", line 1", "  File \"#{letters}", "a.bc/", "a.bc/a:b", "a.bc/#{"a/" * 29_000}",
     "a.bc/a:#{"a-" * 29_000}",
     "a.bc/#{"a.b" * 19_000}", "a/b:latest"].each do |part|
      terminal = build_terminal(cols: 1000, rows: 62)
      terminal.feed(part * [60_000 / part.length, 1].max)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      Obentou::Input::Hints.new(terminal.screen)
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2, part[0, 20]
    end
  end
end
