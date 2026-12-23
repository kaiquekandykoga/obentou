# frozen_string_literal: true

require "test_helper"

class AppearanceTest < Test::Unit::TestCase
  # A system whose appearance the test chooses.
  class FakeSource
    attr_accessor :scheme, :looks, :closed

    def initialize(scheme = nil)
      @scheme = scheme
      @looks = 0
    end

    def look = @looks += 1
    def close = @closed = true
    def interval = 2
  end

  setup do
    @source = FakeSource.new(:light)
    @time = 100.0
    @changes = []
  end

  def appearance(source = @source)
    Obentou::Appearance.new(source:, clock: -> { @time }) { |scheme| @changes << scheme }
  end

  test "knows the scheme from the start, without a change" do
    appearance = appearance()
    assert_equal :light, appearance.scheme
    appearance.poll
    assert_empty @changes
  end

  test "tells every change once" do
    appearance = appearance()
    @source.scheme = :dark
    3.times { appearance.poll }
    @source.scheme = :light
    appearance.poll
    assert_equal %i[dark light], @changes
    assert_equal :light, appearance.scheme
  end

  test "looks only once in an interval" do
    appearance = appearance()
    10.times { appearance.poll }
    assert_equal 1, @source.looks
    @time += 1.9
    appearance.poll
    assert_equal 1, @source.looks
    @time += 0.1
    2.times { appearance.poll }
    assert_equal 2, @source.looks
  end

  test "looks at once after a refresh" do
    appearance = appearance()
    appearance.refresh
    assert_equal 1, @source.looks
    2.times { appearance.poll }
    assert_equal 2, @source.looks
  end

  test "a source that needs time is no problem" do
    @source.scheme = nil
    appearance = appearance()
    appearance.poll
    assert_nil appearance.scheme
    @source.scheme = :dark
    appearance.poll
    assert_equal [:dark], @changes
  end

  test "keeps what it knows when the source stops to answer" do
    appearance = appearance()
    @source.scheme = nil
    appearance.poll
    assert_equal :light, appearance.scheme
    assert_empty @changes
  end

  test "does nothing after it is closed" do
    appearance = appearance()
    appearance.close
    @source.scheme = :dark
    @time += 10
    appearance.refresh
    appearance.poll
    assert_true @source.closed
    assert_equal 1, @source.looks
    assert_empty @changes
  end

  test "works without a block" do
    appearance = Obentou::Appearance.new(source: @source)
    @source.scheme = :dark
    appearance.poll
    assert_equal :dark, appearance.scheme
  end

  data("dark" => ["(<<uint32 1>>,)\n", :dark], "light" => ["(<<uint32 2>>,)\n", :light],
       "no preference" => ["(<<uint32 0>>,)\n", :light], "unknown number" => ["(<<uint32 7>>,)\n", :light],
       "newer method" => ["(<uint32 1>,)\n", :dark], "nothing" => ["", nil], "other" => ["(<<'x'>>,)", nil],
       "broken" => ["\xFF\xFE", nil])
  test "reads the answer of the portal" do |(answer, expected)|
    assert_equal expected, Obentou::Appearance::Portal.parse(answer)
  end
end
