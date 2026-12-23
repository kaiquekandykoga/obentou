# frozen_string_literal: true

require "test_helper"

# What programs ask with DCS: settings (DECRQSS) and capabilities (XTGETTCAP).
class TerminalDeviceControlTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)
  def hex(text) = text.unpack1("H*")

  data("nothing" => ["", "0"],
       "attributes" => ["1;2;3;5;7;8;9;53", "0;1;2;3;5;7;8;9;53"],
       "an underline" => ["4", "0;4"],
       "a curly underline" => ["4:3", "0;4:3"],
       "palette colors" => ["31;102", "0;31;102"],
       "bright and dark colors" => ["95;44", "0;95;44"],
       "indexed colors" => ["38;5;16;48;5;255", "0;38:5:16;48:5:255"],
       "direct colors" => ["48;2;1;2;3", "0;48:2::1:2:3"],
       "underline colors" => ["58:5:3;4:5", "0;4:5;58:5:3"])
  test "tells the style with" do |(params, expected)|
    feed("\e[#{params}m\eP$qm\e\\")
    assert_equal "\eP1$r#{expected}m\e\\", @replies
  end

  test "tells the scroll region" do
    feed("\eP$qr\e\\\e[2;3r\eP$qr\e\\")
    assert_equal "\eP1$r1;4r\e\\\eP1$r2;3r\e\\", @replies
  end

  data((1..6).to_h { |code| ["cursor style #{code}", code] })
  test "tells" do |code|
    feed("\e[#{code} q\eP$q q\e\\")
    assert_equal "\eP1$r#{code} q\e\\", @replies
  end

  data("unknown" => "x", "empty" => "", "longer" => "mm")
  test "refuses a setting that is" do |setting|
    feed("\eP$q#{setting}\e\\")
    assert_equal "\eP0$r\e\\", @replies
  end

  test "answers each capability, also when the question arrives in pieces" do
    "\eP+q#{hex("Co")};#{hex("nope")};#{hex("TN")}\e\\".each_char { |char| feed(char) }
    assert_equal "\eP1+r#{hex("Co")}=#{hex("256")}\e\\\eP0+r#{hex("nope")}\e\\" \
                 "\eP1+r#{hex("TN")}=#{hex("xterm-256color")}\e\\", @replies
  end

  data(%w[TN name Co colors RGB Tc Su Smulx Setulc Ss Se Ms setrgbf setrgbb].to_h { |name| [name, name] })
  test "has the capability" do |name|
    feed("\eP+q#{hex(name)}\e\\")
    assert_match(/\A\eP1\+r#{hex(name)}(=\h+)?\e\\\z/, @replies)
  end

  test "a capability without a value has only its name" do
    feed("\eP+q#{hex("Tc")}\e\\")
    assert_equal "\eP1+r#{hex("Tc")}\e\\", @replies
  end

  test "keeps the case of the digits in the question" do
    feed("\eP+q6E6F\e\\")
    assert_equal "\eP0+r6E6F\e\\", @replies
  end

  data("no hexadecimal" => "zz", "half a character" => "546", "a line break" => "54\n4E", "nothing" => "",
       "too long" => "54" * 1000)
  test "does not repeat a name that is" do |name|
    feed("\eP+q#{name}\e\\")
    assert_equal "\eP0+r\e\\", @replies
  end

  test "answers a limited number of capabilities" do
    feed("\eP+q#{([hex("Co")] * 1000).join(";")}\e\\")
    assert_equal Obentou::Terminal::DeviceControl::NAME_LIMIT, @replies.scan("\eP1").size
  end
end
