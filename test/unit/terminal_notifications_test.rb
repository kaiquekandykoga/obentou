# frozen_string_literal: true

require "test_helper"

class TerminalNotificationsTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)
  def base64(text) = [text].pack("m0")

  data(
    "OSC 9" => ["9;Hello; you", "", "Hello; you"],
    "OSC 9 with a number in the text" => ["9;5 files", "", "5 files"],
    "OSC 9 with only a number" => ["9;137", "", "137"],
    "OSC 9 that begins with a number" => ["9;2024;done", "", "2024;done"],
    "OSC 9 with the number after the last ConEmu command" => ["9;13;x", "", "13;x"],
    "OSC 9 with a zero" => ["9;0;x", "", "0;x"],
    "OSC 9 with a leading zero" => ["9;04;1;50", "", "04;1;50"],
    "OSC 777" => ["777;notify;Title;a;b", "Title", "a;b"],
    "OSC 777 with only a title" => ["777;notify;Title", "Title", ""],
    "OSC 777 with only a body" => ["777;notify;;body", "", "body"],
    "OSC 99" => ["99;;Hello", "Hello", ""],
    "OSC 99 with a body" => ["99;i=1:p=body;a;b", "", "a;b"],
    "OSC 99 in Base64" => ["99;e=1;#{["弁当"].pack("m0")}", "弁当", ""],
    "OSC 99 with unknown keys" => ["99;u=2:zz=9:a;Hello", "Hello", ""],
    "control characters" => ["9;a\n\u0085\tb", "", "a b"],
    "damaged text in Base64" => ["99;e=1;#{["a\xFF"].pack("m0")}", "a\uFFFD", ""]
  )
  test "notifies with" do |(command, title, body)|
    [["\e]#{command}\a"], "\e]#{command}\a".b.each_char].each do |chunks|
      @terminal = build_terminal
      chunks.each { |chunk| feed(chunk) }
      assert_equal [[:notification, title, body]], @events
    end
  end

  data("nothing" => "9;", "no text" => "9", "spaces" => "9; \n ", "a ConEmu command" => "9;1;100",
       "another ConEmu command" => "9;12", "an unknown extension" => "777;foo;a;b",
       "OSC 777 without text" => "777;notify", "OSC 777 without anything" => "777",
       "OSC 99 without text" => "99;i=1;", "OSC 99 without anything" => "99",
       "OSC 99 that closes one" => "99;i=1:p=close;x", "OSC 99 with an icon" => "99;i=1:p=icon;AAAA")
  test "does not notify with" do |command|
    feed("\e]#{command}\a")
    assert_empty @events
  end

  test "does not notify with any command of ConEmu" do
    (1..12).each { |number| feed("\e]9;#{number}\a\e]9;#{number};\a\e]9;#{number};text\a") }
    assert_empty @events
  end

  test "joins the parts of a notification, also when they arrive in pieces" do
    input = "\e]99;i=1:d=0;Hel\e\\\e]99;i=2:d=0;other\e\\\e]99;i=1:d=0;lo\e\\" \
            "\e]99;i=1:d=0:p=body:e=1;#{base64("a 弁".b[0, 3])}\e\\\e]99;i=1:p=body:e=1;#{base64("a 弁".b[3..])}\e\\"
    input.each_byte { |byte| feed(byte.chr) }
    assert_equal [[:notification, "Hello", "a 弁"]], @events
  end

  test "a part that is not supported can be the last one" do
    feed("\e]99;i=1:d=0;Hello\a\e]99;i=1:d=1:p=icon;AAAA\a")
    assert_equal [[:notification, "Hello", ""]], @events
  end

  test "tells what notifications can have" do
    feed("\e]99;i=a-1\u5F01:p=?;\e\\\e]99;p=?\a")
    assert_equal "\e]99;i=a-1:p=?;o=always:p=title,body,?\e\\\e]99;i=0:p=?;o=always:p=title,body,?\a", @replies
    assert_empty @events
  end

  test "cuts long notifications" do
    long = "弁" * 5000
    feed("\e]9;#{long}\a\e]777;notify;#{long};#{long}\a\e]99;d=0;#{long}\a\e]99;p=body:e=1;#{base64(long)}\a")
    assert_equal([[0, 1024], [256, 1024], [256, 1024]], @events.map { |_, title, body| [title.size, body.size] })
    assert_equal ["弁"], @events.flat_map { |_, title, body| (title + body).chars }.uniq
  end

  test "remembers a limited number of notifications" do
    limit = Obentou::Terminal::Notifications::PENDING_LIMIT
    feed((0..limit).map { |id| "\e]99;i=#{id}:d=0;Title\a" }.join)
    feed((0..limit).map { |id| "\e]99;i=#{id}:p=body;Body\a" }.join)
    assert_equal ["", *["Title"] * limit], @events.map { |event| event[1] }.sort_by(&:size)
    assert_equal limit + 1, @events.size
  end

  test "a full reset forgets the parts of notifications" do
    feed("\e]99;d=0;Title\a\ec\e]99;;x\a")
    assert_equal [[:notification, "x", ""]], @events
  end

  data(
    "normal" => ["1;50", [:normal, 50]], "too much" => ["1;250", [:normal, 100]],
    "no number" => ["1", [:normal, 0]], "an empty number" => ["1;", [:normal, 0]],
    "error" => ["2;30", [:error, 30]], "error without a number" => ["2", [:error, 100]],
    "indeterminate" => ["3", [:indeterminate, nil]], "indeterminate with a number" => ["3;20", [:indeterminate, nil]],
    "paused" => ["4;10", [:paused, 10]], "a huge number" => ["1;#{"9" * 5000}", [:normal, 100]]
  )
  test "shows the progress" do |(command, expected)|
    "\e]9;4;#{command}\e\\".each_char { |char| feed(char) }
    assert_equal expected, @terminal.progress
    assert_equal [[:progress, *expected]], @events
  end

  data("no state" => "4", "an empty state" => "4;", "an unknown state" => "4;5;10", "a word" => "4;1;abc",
       "a negative number" => "4;1;-5", "a removal" => "4;0")
  test "there is no progress after" do |command|
    feed("\e]9;#{command}\a")
    assert_nil @terminal.progress
    assert_empty @events
  end

  data("error" => ["2", :error], "paused" => ["4;", :paused])
  test "keeps the last number for" do |(command, state)|
    feed("\e]9;4;1;42\a\e]9;4;#{command}\a")
    assert_equal [state, 42], @terminal.progress
  end

  data("its removal" => "\e]9;4;0;50\a", "a prompt" => "\e]133;A\a", "the end of a command" => "\e]133;D;0\a",
       "a full reset" => "\ec")
  test "the progress goes away with" do |input|
    feed("\e]9;4;1;42\a#{input}#{input}")
    assert_nil @terminal.progress
    assert_equal [[:progress, :normal, 42], [:progress, nil, nil]], @events
  end
end
