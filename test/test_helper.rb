# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "test/unit"
require "obentou"

module TerminalHelpers
  # Builds a terminal and records everything it reports to the outside world.
  def build_terminal(cols: 10, rows: 4, **)
    @replies = +""
    @events = []
    Obentou::Terminal.new(cols:, rows:, **).tap do |terminal|
      terminal.on_reply { |bytes| @replies << bytes }
      terminal.on_event { |name, *args| @events << [name, *args] }
    end
  end

  def screen_text(terminal)
    terminal.screen.lines.map { |line| line.text.rstrip }
  end

  def cursor(terminal)
    [terminal.screen.x, terminal.screen.y]
  end

  def style_at(terminal, x, y)
    terminal.screen.lines[y].styles[x]
  end
end
