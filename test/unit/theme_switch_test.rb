# frozen_string_literal: true

require "test_helper"

class ThemeSwitchTest < Test::Unit::TestCase
  class FakeAppearance
    attr_accessor :scheme
    attr_reader :calls

    def initialize(scheme, &block)
      @scheme = scheme
      @block = block
      @calls = []
    end

    def change(scheme) = @block.call(@scheme = scheme)
    def poll = @calls << :poll
    def refresh = @calls << :refresh
    def close = @calls << :close
  end

  setup do
    @scheme = :dark
    @created = []
    @replies = +""
    @terminal = Obentou::Terminal.new(cols: 10, rows: 3)
    @terminal.on_reply { |bytes| @replies << bytes }
    @terminal.feed("\e[?2031h")
    @switch = Obentou::ThemeSwitch.new(@terminal, appearance: lambda { |&block|
      FakeAppearance.new(@scheme, &block).tap { |appearance| @created << appearance }
    }) { @changes = (@changes || 0) + 1 }
  end

  def config(&) = Obentou::Config.new.tap(&)
  def background = @terminal.palette.background
  def theme(name) = Obentou::Theme.fetch(name)
  def pair = config { |config| config.theme(light: :light, dark: :gruvbox) }

  test "one theme does not look at the system" do
    @switch.use(config { |config| config.theme(:gruvbox) })
    @switch.poll
    @switch.refresh
    assert_equal [theme(:gruvbox).background, []], [background, @created]
  end

  test "a pair follows the system, with the changed colors" do
    @switch.use(pair.tap { |config| config.colors(cursor: "#123456") })
    assert_equal [theme(:gruvbox).background, 0x123456], [background, @terminal.palette.cursor]
    @created.first.change(:light)
    assert_equal [theme(:light).background, 0x123456], [background, @terminal.palette.cursor]
    @switch.poll
    @switch.refresh
    assert_equal %i[poll refresh], @created.first.calls
    assert_equal 1, @changes
  end

  test "is light as long as the system is unknown" do
    @scheme = nil
    @switch.use(pair)
    assert_equal theme(:light).background, background
  end

  test "tells the program once when light becomes dark, and not otherwise" do
    @switch.use(pair)
    @replies.clear
    @switch.show(theme(:obentou))
    @switch.use(pair)
    assert_empty @replies
    @created.first.change(:light)
    assert_equal "\e[?997;2n", @replies
    @switch.show(theme(:gruvbox))
    assert_equal "\e[?997;2n\e[?997;1n", @replies
  end

  test "the theme of a script stays until the system changes" do
    @switch.use(pair)
    @switch.show(theme(:solarized_dark))
    assert_equal theme(:solarized_dark).background, background
    @created.first.change(:light)
    assert_equal theme(:light).background, background
  end

  data("one theme" => proc { |config| config.theme(:light) },
       "a pair" => proc { |config| config.theme(light: :light, dark: :gruvbox) })
  test "the theme of a script stays when the configuration still has the same one" do |setting|
    @switch.use(config(&setting))
    @switch.show(theme(:solarized_dark))
    @replies.clear
    @switch.use(config(&setting).tap { |config| config.colors(cursor: "#123456") })
    assert_equal [theme(:solarized_dark).background, 0x123456, ""], [background, @terminal.palette.cursor, @replies]
  end

  data("another one" => [:light, [:gruvbox]], "a pair" => [:light, [{ light: :light, dark: :gruvbox }]],
       "one of the pair" => [{ light: :gruvbox, dark: :light }, [:gruvbox]],
       "another pair" => [{ light: :light, dark: :obentou }, [{ light: :light, dark: :gruvbox }]])
  test "the theme of a script goes when the configuration has" do |(before, (after))|
    set = ->(setting) { config { |config| setting.is_a?(Hash) ? config.theme(**setting) : config.theme(setting) } }
    @switch.use(set.call(before))
    @switch.show(theme(:solarized_dark))
    2.times do
      @switch.use(set.call(after))
      assert_equal theme(:gruvbox).background, background
    end
  end

  test "the program is told when a reload takes a dark theme of a script away" do
    @switch.use(config { |config| config.theme(:light) })
    @switch.show(theme(:obentou))
    @replies.clear
    @switch.use(config { |config| config.theme(light: :light, dark: :light) })
    assert_equal "\e[?997;2n", @replies
  end

  test "the theme of a script does not come back after the system has changed" do
    @switch.use(pair)
    @switch.show(theme(:solarized_dark))
    @created.first.change(:light)
    @switch.use(pair)
    assert_equal theme(:light).background, background
  end

  data("one theme" => proc { |config| config.theme(:gruvbox) },
       "a pair" => proc { |config| config.theme(light: :light, dark: :gruvbox) })
  test "a reload with the same colors keeps those that programs have set" do |setting|
    @switch.use(config(&setting))
    @terminal.feed("\e]4;1;#00ff00\a\e]11;#101010\a\e]12;#ff0000\a")
    colors = -> { [@terminal.palette[1], background, @terminal.palette.cursor] }
    @switch.use(config(&setting))
    assert_equal [0x00ff00, 0x101010, 0xff0000], colors.call
    @switch.use(config(&setting).tap { |config| config.colors(cursor: "#123456") })
    assert_equal [theme(:gruvbox).ansi[1], theme(:gruvbox).background, 0x123456], colors.call
  end

  test "a script and the system always bring all colors of a theme" do
    @switch.use(config { |config| config.theme(light: :gruvbox, dark: :gruvbox) })
    [-> { @switch.show(theme(:gruvbox)) }, -> { @created.first.change(:light) }].each do |change|
      @terminal.feed("\e]12;#ff0000\a")
      change.call
      assert_equal theme(:gruvbox).cursor, @terminal.palette.cursor
    end
  end

  test "a reload keeps one connection to the system, or ends it" do
    @switch.use(pair)
    @switch.use(pair)
    assert_equal 1, @created.size
    @switch.use(config { |config| config.theme(:light) })
    assert_equal [:close], @created.first.calls
    @created.first.change(:dark)
    assert_equal theme(:light).background, background
    @switch.close
    assert_equal [:close], @created.first.calls
  end
end
