# frozen_string_literal: true

require "test_helper"
require "private_tmux"

# A real tmux scrolls panes that are next to each other with side margins, and
# fills with rectangles, when the terminal says that it knows them.
class TmuxMarginsTest < Test::Unit::TestCase
  include PrivateTmux

  PANE = "\#{pane_left} \#{pane_top} \#{pane_width} \#{pane_height}"
  # Lines that wrap, wide characters and colors.
  OUTPUT = 'i=0; while [ $i -lt 90 ]; do i=$((i+1)); printf "$i 弁当 \033[4%dm一二三四五六七八九十\033[0m abcdefghijklmnop\n" ' \
           "$((i%8)); [ $((i%30)) = 0 ] && sleep 0.05; done; exec cat"

  setup do
    @lock = Mutex.new
    @terminal = Obentou::Terminal.new(cols: 80, rows: 24)
    @terminal.on_reply { |bytes| writer.write(bytes) }
  end

  teardown { stop_tmux }

  test "panes that are next to each other show what tmux knows" do
    start_tmux(*features, "new", "/bin/cat")
    eventually("tmux knows the terminal") { tmux("list-clients", "-F", "\#{client_termfeatures}").include?("margins") }
    tmux("split-window", "-h", "cat")
    tmux("split-window", "-v", "cat")
    panes = tmux("list-panes", "-F", "\#{pane_id}").split
    panes.each { |pane| tmux("respawn-pane", "-k", "-t", pane, "sh", "-c", OUTPUT) }
    eventually("the panes end") do
      panes.all? { |pane| tmux("capture-pane", "-p", "-t", pane).include?("\n90 ") }
    end
    assert_same_text(panes)
    assert_match(/\e\[\d+;\d+s/, @lock.synchronize { @shown.dup })

    tmux("copy-mode", "-t", panes[1])
    5.times { tmux("send-keys", "-t", panes[1], "-X", "-N", "3", "scroll-up") }
    tmux("send-keys", "-t", panes[1], "-X", "-N", "4", "scroll-down")
    tmux("send-keys", "-t", panes[1], "-X", "cancel")
    assert_same_text(panes)
  end

  private

  # Before 3.5, tmux does not find out by itself what the terminal can do.
  def features
    return [] unless AVAILABLE

    # A build of the newest source can have no number.
    version = `#{PROGRAM.shellescape} -V`.scan(/\d+/).map(&:to_i)
    version.any? && (version <=> [3, 5]).negative? ? ["-T", "margins,rectfill"] : []
  end

  def writer
    sleep 0.01 until (terminal = @terminals&.last)
    terminal[1]
  end

  def collect(reader)
    loop do
      bytes = reader.readpartial(16 * 1024)
      @lock.synchronize do
        @shown << bytes
        @terminal.feed(bytes)
      end
    end
  rescue SystemCallError, IOError
    nil
  end

  def assert_same_text(panes)
    expected = panes.to_h { |pane| [pane, tmux("capture-pane", "-p", "-t", pane).lines.map(&:rstrip)] }
    shown = nil
    eventually("the terminal shows it") { (shown = shown_text(panes)) == expected }
  rescue Test::Unit::AssertionFailedError
    assert_equal expected, shown
  end

  def shown_text(panes)
    panes.to_h do |pane|
      left, top, width, height = tmux("display-message", "-p", "-t", pane, PANE).split.map(&:to_i)
      lines = @lock.synchronize { @terminal.screen.lines[top, height].map { |line| line.text(left, width).rstrip } }
      [pane, lines]
    end
  end
end
