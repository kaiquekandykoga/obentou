# frozen_string_literal: true

require "test_helper"

# Lines that are not written as ":12" after a path, and the hashes of a range.
class HintsPlacesTest < Test::Unit::TestCase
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
    "a path" => ["/usr/local//lib/x", ["/usr/local//lib/x"]], "a line" => ["/a//b.rb:12", ["/a//b.rb:12"]],
    "other roots" => ["~/a//b ./a//b ../a//b $X/a//b ${X}//b .//a",
                      ["~/a//b", "./a//b", "../a//b", "$X/a//b", "${X}//b", ".//a"]],
    "a message" => ["/a//b.sh: line 3: x", ["/a//b.sh:3"]],
    "no root" => ["a//b me@host:a//b x://a//b", []], "a comment" => ["//comment // a x;//b", []],
    "another computer" => ["//host/x //host/a//b", []]
  )
  test "a doubled slash in a path with a root:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "grep" => [".env:3:KEY=1", [".env:3"]], "the end" => ["see .bashrc:12", [".bashrc:12"]],
    "a message" => [".zshrc:12: parse error", [".zshrc:12"]], "brackets" => ["(.bashrc:4)", [".bashrc:4"]],
    "a column" => [".gitignore:5 .tool-versions:1:2", [".gitignore:5", ".tool-versions:1:2"]],
    "quotes" => ["'.env:3' \".env:4\" --file=.env:5", [".env:3", ".env:4", ".env:5"]],
    "no file" => [".5:3 foo .:3 ..a:3 .env .env: .env:x", []],
    "a call" => ["foo().bar:3 a[1].b:3 \"x\".foo:3 {}.c:3", []], "a call of a name" => ["x.foo:3", ["x.foo:3"]]
  )
  test "finds a line in a file whose name begins with a dot:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "blanks" => ["lib/a.rb-12-  foo", ["lib/a.rb:12"]], "a word" => ["lib/a.rb-12-require \"x\"", ["lib/a.rb:12"]],
    "nothing" => ["lib/a.rb-12-", ["lib/a.rb:12"]],
    "a path" => ["lib/a.rb-12-  see /x/y", ["lib/a.rb:12", "/x/y"]],
    "a path without a blank" => ["lib/a.rb-12-/x/y:3", ["lib/a.rb:12", "/x/y:3"]],
    "an image" => ["lib/a.yml-12-image:1.2", ["lib/a.yml:12"]],
    "another number" => ["/a-1-b/c.d.rb-12-e.rb-13-", ["/a-1-b/c.d.rb:12"]],
    "brackets" => ["src/[id]/$x.ts-3-a", ["src/[id]/$x.ts:3"]],
    "a date" => ["logs/a.log-2024-01-02 x", ["logs/a.log-2024-01-02"]],
    "the line of a log" => ["logs/a.log-12-2024-01-02 x", ["logs/a.log:12"]],
    "another place" => ["x lib/a.rb-12-b", ["lib/a.rb-12-b"]], "no slash" => ["a.rb-12-b a.rb-12-b/c", ["a.rb-12-b/c"]],
    "no extension" => ["bin/a-12-b", ["bin/a-12-b"]], "a version" => ["pkg/a-1.2-3-b", ["pkg/a-1.2-3-b"]],
    "a name with a dot" => ["a/.b-12-c", ["a/.b-12-c"]]
  )
  test "finds the line that grep prints before its context:" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "a line" => ["src/a.rb#L10", ["src/a.rb:10"]], "lines" => ["(src/a.rb#L10-L20)", ["src/a.rb:10"]],
    "a name" => ["a.rb#L3.", ["a.rb:3"]],
    "a column" => ["src/a.rb#L10C5 b/c.d#L1C2-L3C4", ["src/a.rb:10:5", "b/c.d:1:2"]],
    "no line" => ["Foo#Lx Foo#L3 a.rb#L a.rb#L3x a.rb#l3", []],
    "no extension" => ["src/a#L3 src/a.rb#Lx", ["src/a", "src/a.rb"]]
  )
  test "finds the line in the fragment of a path:" do |(text, paths)|
    assert_paths paths, text
  end

  test "a line in the fragment of a link belongs to the link" do
    assert_equal [[:link, "https://a.b/c.rb#L10-L20"]], found("https://a.b/c.rb#L10-L20")
  end

  data(
    "a shell" => ["/a/script.sh: line 12: foo: command not found", ["/a/script.sh:12"]],
    "a shell in a directory" => ["./script.sh: line 12: x", ["./script.sh:12"]],
    "a shell and a name" => ["script.sh: line 12: x", ["script.sh:12"]],
    "a shell and no extension" => ["bin/run: line 3: ./x: No such file", ["bin/run:3", "./x"]],
    "dash" => ["/a/x.sh: 12: foo: not found", ["/a/x.sh:12"]],
    "dash in a directory" => ['./x.sh: 12: Syntax error: "(" unexpected', ["./x.sh:12"]],
    "dash and a name" => ["x.sh: 12: foo: not found", ["x.sh:12"]],
    "dash and no extension" => ["./configure: 12: foo: not found", ["./configure:12"]],
    ".NET" => ["   at A.B.C() in /a/B.cs:line 12", ["/a/B.cs:12"]], ".NET and a name" => ["B.cs:line 12", ["B.cs:12"]],
    "PHP" => ["PHP Fatal error:  x in /a/b.php on line 12", ["/a/b.php:12"]],
    "PHP and a name" => ["x in b.php on line 12", ["b.php:12"]],
    "Perl" => ["Died at /a/x.pl line 7.", ["/a/x.pl:7"]],
    "Perl and its input" => ["x at lib/A.pm line 7, <STDIN> line 3.", ["lib/A.pm:7"]],
    "Perl and a name" => ["at x.pl line 12.", ["x.pl:12"]],
    "Perl and no extension" => ["x at /usr/bin/x line 12.", ["/usr/bin/x:12"]],
    "OCaml" => ['File "src/a.ml", line 12, characters 3-5:', ["src/a.ml:12"]],
    "OCaml and a name" => ['File "a.ml", line 12, characters 3-5:', ["a.ml:12"]],
    "OCaml and lines" => ['File "a.ml", lines 12-14, characters 3-5:', ["a.ml:12"]],
    "OCaml and a blank" => ['File "my dir/a.ml", lines 12-14, characters 3-5:', ["my dir/a.ml:12"]],
    "Terraform" => ['on main.tf line 12, in resource "x" "y":', ["main.tf:12"]],
    "Terraform and a directory" => ["  on modules/a/main.tf line 12:", ["modules/a/main.tf:12"]],
    "Terraform and a box" => ["│   on main.tf line 12:", ["main.tf:12"]],
    "Maven" => ["[ERROR] /a/B.java:[12,5] cannot find symbol", ["/a/B.java:12:5"]],
    "Kotlin" => ["e: /a/B.kt: (12, 5): x", ["/a/B.kt:12:5"]]
  )
  test "finds the line in a message of" do |(text, paths)|
    assert_paths paths, text
  end

  data(
    "a shell without a file" => ["bash: line 1: x -bash: line 1: x", []],
    "a shell with its path" => ["/bin/bash: line 1: x /bin/sh: line 1: x", ["/bin/bash", "/bin/sh"]],
    "dash without a file" => ["sh: 1: foo: not found /bin/sh: 1: foo: not found", ["/bin/sh"]],
    "a count" => ["a/b.c: 12 errors /a/b: 12 files a/b: 12:", ["a/b.c", "/a/b", "a/b"]],
    "a time" => ["/a/b.log: 12:30:45 x", ["/a/b.log"]],
    "a file" => ["the file on line 12, foo on line 12, in foo on line 12", []],
    "reading" => ["read a/b line by line", ["a/b"]], "no number" => ["in Foo.bar on line x", []],
    "a choice" => ["use and/or on line 12", ["and/or"]],
    "a name" => ["Foo.bar on line 12, Foo.bar line 12, main.tf line 12", []],
    "the end of a word" => ["main x.pl on line 1, that x.pl line 1", []],
    "an ordinal" => ["at a/b.c line 12th", ["a/b.c"]], "a sentence" => ["look at a/b. line 12", ["a/b"]],
    "a number" => ["/a/b.rb: (12) /a/b.rb: [1,2]", ["/a/b.rb", "/a/b.rb"]],
    "values" => ["a.b:[12,5] a.b: (12, 5): x", []], "another line" => ["at a.pl:3 line 12", ["a.pl:3"]],
    "a long number" => ["at a/b.pl line #{"1" * 50}", ["a/b.pl"]]
  )
  test "finds no line in" do |(text, paths)|
    assert_paths paths, text
  end

  test "the label of a place in a message is at the beginning of the path" do
    { 'File "a.ml", line 12, characters 3-5:' => 6, "│   on main.tf line 12:" => 7, "e: /a/B.kt: (1, 5): x" => 3,
      "lib/a.rb-12- x" => 0, "é src/a.rb#L10" => 2 }.each do |text, column|
      assert_equal [column], hints(text).map(&:column), text
    end
  end

  data(
    "digits on the right" => ["21be0ec..5201974", %w[21be0ec 5201974]],
    "digits on the left" => ["Updating 5201974...21be0ec,", %w[5201974 21be0ec]],
    "letters on one side" => ["defaced..21be0ec", %w[defaced 21be0ec]],
    "a diff" => ["index 1234567..abcdef0 100644", %w[1234567 abcdef0]],
    "a diff of a merge" => ["index 1234567,abcdef0..1111111", %w[1234567 abcdef0 1111111]],
    "a diff with only digits" => ["index 1234567..7654321 100644", %w[1234567 7654321]],
    "long ones" => ["#{"1" * 40}..#{"a1" * 20}", ["1" * 40, "a1" * 20]],
    "numbers" => ["1234567..7654321 x index 1234567..7654321", []],
    "no range" => ["index 1234567 21be0ec 5201974 21be0ec.5201974 5201974,21be0ec", %w[21be0ec 21be0ec 21be0ec]],
    "too short" => ["21be0ec..520197", %w[21be0ec]],
    "a new file" => ["index 0000000..62301b3", %w[62301b3]],
    "a deleted file" => ["index e69de29..0000000", %w[e69de29]],
    "a new file with only digits" => ["index 0000000..1234567", %w[1234567]],
    "a new file in a merge" => ["index 0000000,0000000..62301b3", %w[62301b3]],
    "a long null id" => ["#{"0" * 40}..#{"a1" * 20}", ["a1" * 20]],
    "many zeros" => ["index 1000000..62301b3", %w[1000000 62301b3]]
  )
  test "finds both hashes of a range:" do |(text, hashes)|
    assert_equal hashes.map { |hash| [:hash, hash] }, found(text)
  end

  test "the labels of a range are at its hashes" do
    assert_equal [6, 14, 23], hints("index 1234567,abcdef0..1111111").map(&:column)
  end

  test "finds the hashes of sha256sum, sha384sum and sha512sum" do
    [64, 96, 128].each do |length|
      hash = "a1" * (length / 2)
      assert_equal [[:hash, hash]], found("#{hash}  file.tar.gz"), length
      assert_equal [[:hash, hash]], hints("#{hash}  x.tar.gz", cols: 200).map { [_1.kind, _1.text] }, length
    end
    [41, 63, 65, 95, 97, 127, 129, 192, 256].each { |length| assert_empty found("a1#{"b" * (length - 2)}"), length }
  end

  # The time limit is far above what it needs, for slow computers.
  test "long lines of the signs in places take no long time" do
    letters = "a" * 59_000
    digits = "1" * 59_000
    ["a.sh: 1: ", "a/b: 1:", "a.sh: 1: a", "a.sh: line 1", "a.sh: line 1:", "a: line ", "a:line 1", " on line 1",
     "in a.b on line 1", " in a on line ",
     "at a.pl line ", "at a.pl line 1", "File \"a\", lines 1", "File \"a\", lines 1-",
     "File \"a\", line 1, characters ", "File \"a\", lines #{digits}", "a.b:[1,", "a/b:[1,1]", "a.b: (1, ",
     "a/b: (1, 1)", "/a//", "/a//b ", "$a//",
     "1234567..", "1234567...", "1234567,", "index #{"1234567," * 7000}", "index #{"1234567.." * 6000}", "index ",
     "abcdef0..1234567 ", "a1" * 29_000, "#{"a1" * 64} ", "#{"a1" * 48}..", ".a:1", " .a:1", ".a", " .#{letters}",
     ".#{digits}", "a/b.c-1-", "a/b.c-1", "a/#{".c-1" * 14_000}", "a/(b.c-1-", "a/{b,", "a/b.#{letters}",
     "a/b.c-#{digits}", "a/#{"b/" * 29_000}", "a#{"/" * 59_000}", "/a/#{".a" * 29_000} line 1",
     "/a/#{".a" * 29_000}, line 1", "/#{"a/" * 29_000}a on line 1", "a/b.c#L1", "a/b.c#L1-", "#L1",
     "a/b.c#L#{digits}", "a/b.c line #{digits}", letters, digits].each do |part|
      terminal = build_terminal(cols: 1000, rows: 62)
      terminal.feed(part * [60_000 / part.length, 1].max)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      Obentou::Input::Hints.new(terminal.screen)
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2, part[0, 20]
    end
  end
end
