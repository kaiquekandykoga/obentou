# frozen_string_literal: true

require "test_helper"

class TerminalModesTest < Test::Unit::TestCase
  include TerminalHelpers

  setup { @terminal = build_terminal }

  def feed(text) = @terminal.feed(text)

  data(
    "the last one counts" => ["\e[?1003h\e[?1000h", :mouse_click],
    "a more demanding one" => ["\e[?1000h\e[?1003h", :mouse_motion],
    "several at once" => ["\e[?1003;1002;9h", :mouse_press],
    "resetting the last one" => ["\e[?1000h\e[?1003h\e[?1003l", nil],
    "resetting another one" => ["\e[?1002h\e[?1000l", nil]
  )
  test "mouse tracking is one setting" do |(input, expected)|
    feed(input)
    assert_equal expected, @terminal.mouse_tracking
  end

  test "reports only the mouse tracking that is active" do
    feed("\e[?1003h\e[?1000h\e[?1003$p\e[?1000$p")
    assert_equal "\e[?1003;2$y\e[?1000;1$y", @replies
  end

  KEPT = { 9 => :mouse_press, 1000 => :mouse_click, 1002 => :mouse_drag, 1003 => :mouse_motion, 1004 => :focus_events,
           5 => :reverse_video, 1006 => :mouse_sgr, 1007 => :alternate_scroll, 2004 => :bracketed_paste }.freeze

  data(KEPT.to_h { |code, name| [name.to_s, [code, name]] })
  test "a soft reset keeps" do |(code, name)|
    feed("\e[?#{code}h\e[!p")
    assert_true @terminal.mode?(name)
    feed("\e[?#{code}l\e[!p")
    assert_false @terminal.mode?(name)
    feed("\e[?#{code}h\ec")
    assert_equal Obentou::Terminal::Modes.defaults.include?(name), @terminal.mode?(name)
  end

  test "a soft reset switches the other modes back" do
    feed("\e[?1;6;66h\e[?25l\e[4h\e[!p")
    assert_equal([false] * 4, %i[app_cursor origin app_keypad insert].map { |name| @terminal.mode?(name) })
    assert_true @terminal.cursor_visible?
  end

  test "a soft reset keeps the newline mode and ends the insert mode" do
    feed("\e[4;20h\e[!p\e[20$p\e[4$p")
    assert_equal "\e[20;1$y\e[4;2$y", @replies
  end

  test "the alignment test ends origin mode, but not that of a saved cursor" do
    feed("\e[2;3r\e[?6h\e#8\e[?6$p\e[6n")
    assert_equal "\e[?6;2$y\e[1;1R", @replies
    @replies.clear
    feed("\e[?6h\e7\e#8\e8\e[?6$p")
    assert_equal "\e[?6;1$y", @replies
  end

  ALTERNATE_MODES = [47, 1047, 1049].freeze

  data(ALTERNATE_MODES.product(ALTERNATE_MODES).to_h { |pair| [pair.join(" and "), pair] })
  test "every mode of the alternate screen tells whether it is shown" do |(on, off)|
    query = ALTERNATE_MODES.map { |code| "\e[?#{code}$p" }.join
    answers = [1, 2].map { |state| ALTERNATE_MODES.map { |code| "\e[?#{code};#{state}$y" }.join }
    feed("\e[?#{on}h#{query}\e[?#{off}l#{query}")
    assert_equal answers.join, @replies
  end

  test "mode 1049 saves the cursor and clears the alternate screen that is already shown" do
    feed("\e[?1049habc\e[31m\e[?1049h")
    assert_equal ["", "", "", ""], screen_text(@terminal)
    assert_equal [3, 0], cursor(@terminal)
    feed("\e[m\e[3;1H\e8x")
    assert_equal "   x", screen_text(@terminal)[0]
    assert_equal 1, style_at(@terminal, 3, 0).fg
  end

  test "mode 1049 restores the cursor of the primary screen that is already shown" do
    feed("ab\e[31m\e7\e[m\e[3;3H\e[?1049lx")
    assert_equal "abx", screen_text(@terminal)[0]
    assert_equal 1, style_at(@terminal, 2, 0).fg
  end

  test "mode 1049 resets a cursor that was never saved" do
    feed("\e[31mab\e[3;3H\e[?1049lx")
    assert_equal "xb", screen_text(@terminal)[0]
    assert_equal Obentou::Style::DEFAULT, style_at(@terminal, 0, 0)
  end

  test "mode 1049 cancels a pending wrap until it is switched off" do
    feed("0123456789\e[?1049hx")
    assert_equal ["         x", ""], screen_text(@terminal).first(2)
    feed("\e[?1049lx")
    assert_equal %w[0123456789 x], screen_text(@terminal).first(2)
  end

  # Only entering with mode 1049 and leaving with mode 1047 clear it.
  data(ALTERNATE_MODES.product(ALTERNATE_MODES, ALTERNATE_MODES).to_h { |modes| [modes.join(" and "), modes] })
  test "the alternate screen keeps its text after the modes" do |(first, off, second)|
    feed("\e[?#{first}habc\e[?#{off}l\e[?#{second}h")
    cleared = off == 1047 || second == 1049
    assert_equal (cleared ? "" : "abc"), screen_text(@terminal)[0]
  end

  data("mode 47" => 47, "mode 1047" => 1047, "mode 1049" => 1049)
  test "both screens have the same scroll region in" do |code|
    feed("\e[2;3r\e[?#{code}h\e[3;1Hx\ny\e[4;1Hz\n")
    assert_equal ["", "x", " y", "z"], screen_text(@terminal)
    feed("\e[1;2r\e[?#{code}l\e[2;1Hx\ny")
    assert_equal ["x", " y", "", ""], screen_text(@terminal)
  end

  test "mode 1049 clears the alternate screen with the background of the program" do
    feed("\e[41m\e[?1049h")
    assert_equal([1, 1], [[0, 0], [9, 3]].map { |x, y| style_at(@terminal, x, y).bg })
  end

  test "mode 1047 clears the alternate screen with the background of the program when it goes" do
    feed("\e[?1047h\e[41m\e[?1047l\e[m\e[?47h")
    assert_equal 1, style_at(@terminal, 0, 0).bg
  end

  # Mode 1047 clears the alternate screen when it goes, and that cancels a wrap.
  data("mode 47" => [47, "", "x"], "mode 1047" => [1047, "         x", ""])
  test "a pending wrap survives the switch of the screen by" do |(code, *expected)|
    feed("0123456789\e[?#{code}hx")
    assert_equal ["", "x"], screen_text(@terminal).first(2)
    feed("\r0123456789\e[?#{code}lx")
    assert_equal ["0123456789", *expected], screen_text(@terminal).first(3)
  end

  data("mode 47" => 47, "mode 1047" => 1047)
  test "nothing happens to the screen that is already shown in" do |code|
    feed("ab\e7\e[2;3H\e[?#{code}l")
    assert_equal [2, 1], cursor(@terminal)
    feed("\e[?#{code}hcd\e[?#{code}h")
    assert_equal "  cd", screen_text(@terminal)[1]
    assert_equal [4, 1], cursor(@terminal)
  end

  # As in xterm, one setting tells how positions of the mouse are encoded.
  test "the last encoding of the mouse counts" do
    feed("\e[?1006h\e[?1016h\e[?1006;1016$p\e[?1016$p")
    assert_equal([false, true], %i[mouse_sgr mouse_pixels].map { |name| @terminal.mode?(name) })
    assert_equal "\e[?1006;2$y\e[?1016;1$y", @replies
    feed("\e[?1016l")
    assert_equal([false, false], %i[mouse_sgr mouse_pixels].map { |name| @terminal.mode?(name) })
  end

  data("pixels" => [1016, 1006], "cells" => [1006, 1016])
  test "switching off an encoding that is not active keeps" do |(active, other)|
    feed("\e[?#{active}h\e[?#{other}l\e[?#{active}$p\e[?#{other}$p")
    assert_equal "\e[?#{active};1$y\e[?#{other};2$y", @replies
  end

  test "grapheme clusters are always on" do
    feed("\e[?2027$p\e[?2027l\e[?2027$p\e[?2027h\e[?2027$p\e[2027$p")
    assert_equal "#{"\e[?2027;3$y" * 3}\e[2027;0$y", @replies
  end

  test "reports the size when it is asked to, and at once" do
    @terminal.set_cell_size(8, 16)
    @terminal.report_size
    assert_empty @replies
    feed("\e[?2048h")
    assert_equal "\e[48;4;10;64;80t", @replies
    @terminal.resize(20, 5)
    @terminal.report_size
    assert_equal "\e[48;4;10;64;80t\e[48;5;20;80;160t", @replies
    feed("\e[?2048l")
    @replies.clear
    @terminal.report_size
    assert_empty @replies
  end

  test "reports a new color scheme when it is asked to" do
    @terminal.report_color_scheme
    assert_empty @replies
    feed("\e[?2031h")
    assert_empty @replies
    @terminal.report_color_scheme
    @terminal.palette.apply(Obentou::Theme.fetch(:obentou))
    @terminal.report_color_scheme
    assert_equal "\e[?997;2n\e[?997;1n", @replies
  end

  # -- Saved modes (XTSAVE and XTRESTORE) ----------------------------------

  data(
    "off" => ["\e[?1s\e[?1h\e[?1r\e[?1$p", "\e[?1;2$y"],
    "on" => ["\e[?2004h\e[?2004s\e[?2004l\e[?2004r\e[?2004$p", "\e[?2004;1$y"],
    "several at once" => ["\e[?1h\e[?1;2004s\e[?1l\e[?2004h\e[?2004;1r\e[?1$p\e[?2004$p", "\e[?1;1$y\e[?2004;2$y"],
    "again" => ["\e[?1h\e[?1s\e[?1l\e[?1r\e[?1l\e[?1r\e[?1$p", "\e[?1;1$y"],
    "the last value" => ["\e[?1h\e[?1s\e[?1l\e[?1s\e[?1h\e[?1r\e[?1$p", "\e[?1;2$y"],
    "origin mode, which moves the cursor" => ["\e[?6s\e[3;3H\e[?6r\e[6n", "\e[1;1R"],
    "reverse video" => ["\e[?5s\e[?5h\e[?5r\e[?5$p", "\e[?5;2$y"],
    "the cursor" => ["\e[3;3H\e[?1048s\e[H\e[?1048r\e[6n", "\e[3;3R"],
    "a cursor that was saved in another way" => ["\e[3;3H\e7\e[H\e[?1048r\e[6n", "\e[3;3R"],
    "after a soft reset" => ["\e[?1h\e[?1s\e[!p\e[?1r\e[?1$p", "\e[?1;1$y"],
    "mouse tracking" => ["\e[?1000h\e[?1000s\e[?1000l\e[?1003h\e[?1000r\e[?1000$p\e[?1003$p",
                         "\e[?1000;1$y\e[?1003;2$y"],
    "mouse tracking that was not active" => ["\e[?1000h\e[?1002s\e[?1002r\e[?1000$p", "\e[?1000;1$y"],
    "the encoding of the mouse" => ["\e[?1006h\e[?1006s\e[?1016h\e[?1006r\e[?1006$p\e[?1016$p",
                                    "\e[?1006;1$y\e[?1016;2$y"]
  )
  test "restores" do |(input, expected)|
    feed(input)
    assert_equal expected, @replies
    @replies.clear
    @terminal = build_terminal
    input.each_char { |char| feed(char) }
    assert_equal expected, @replies
  end

  test "restores automatic wrapping" do
    feed("\e[?7s\e[?7l\e[?7r\e[?7$p0123456789x")
    assert_equal "\e[?7;1$y", @replies
    assert_equal %w[0123456789 x], screen_text(@terminal).first(2)
  end

  # Unlike xterm, which takes what was never saved for "off".
  test "restoring what was never saved does nothing" do
    codes = Obentou::Terminal::Modes::PRIVATE.keys
    feed("\e[2;3HX")
    before = codes.select { |code| @terminal.mode?(Obentou::Terminal::Modes::PRIVATE[code]) }
    feed("\e[?#{codes.join(";")}r")
    assert_equal(before, codes.select { |code| @terminal.mode?(Obentou::Terminal::Modes::PRIVATE[code]) })
    assert_equal [3, 1], cursor(@terminal)
    assert_empty @replies
  end

  test "ignores unknown and missing modes when it saves and restores" do
    feed("\e[?1h\e[?s\e[?0;3;99999;s\e[?1:2s\e[?r\e[?0;3;99999;r\e[?1:2rx")
    assert_true @terminal.mode?(:app_cursor)
    assert_equal "x", screen_text(@terminal)[0]
  end

  test "a full reset forgets the saved modes" do
    feed("\e[?1h\e[?1s\ec\e[?1r\e[?1$p")
    assert_equal "\e[?1;2$y", @replies
  end

  # As in xterm, the three modes save one value, and restoring it neither moves
  # the cursor nor clears a screen.
  data(ALTERNATE_MODES.product(ALTERNATE_MODES).to_h { |pair| [pair.join(" and "), pair] })
  test "restores the screen that was shown with" do |(save, restore)|
    feed("ab\e[?#{save}s\e[?1049hcd\e[?#{restore}r\e[?#{save}$p")
    assert_equal "\e[?#{save};2$y", @replies
    assert_false @terminal.alternate?
    assert_equal "ab", screen_text(@terminal)[0]
    assert_equal [4, 0], cursor(@terminal)
    feed("\e[?47h\e[?#{save}s\e[?47l\e[?#{restore}r")
    assert_true @terminal.alternate?
    assert_equal "  cd", screen_text(@terminal)[0]
  end

  # -- Reverse video (DECSCNM) ---------------------------------------------

  test "reverse video swaps the default colors that are reported" do
    theme = @terminal.palette.theme
    background, foreground = [theme.background, theme.foreground].map { |color| Obentou::Color.to_x11(color) }
    feed("\e[?5h\e]10;?\a\e]11;?\a\e[?5$p\e[?5l\e]10;?\a\e[?5$p")
    assert_equal "\e]10;#{background}\a\e]11;#{foreground}\a\e[?5;1$y\e]10;#{foreground}\a\e[?5;2$y", @replies
  end

  data("a soft reset" => "\e[!p", "the alignment test" => "\e#8", "the alternate screen" => "\e[?1049h",
       "a reset of the colors" => "\e]104\a\e]110\a\e]111\a")
  test "reverse video stays after" do |input|
    feed("\e[?5h#{input}\e[?5$p")
    assert_equal "\e[?5;1$y", @replies
    assert_equal @terminal.palette.theme.foreground, @terminal.palette.background
  end

  test "a full reset ends reverse video" do
    feed("\e[?5h\ec\e[?5$p")
    assert_equal "\e[?5;2$y", @replies
    assert_equal @terminal.palette.theme.background, @terminal.palette.background
  end
end
