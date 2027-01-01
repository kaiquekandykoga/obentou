# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"

# Uses a domain of its own, and only reads the one of the system.
class CoreFoundationTest < Test::Unit::TestCase
  PREVIOUS = [32, 49, 262_144].freeze
  NEXT = [32, 49, 786_432].freeze

  setup do
    omit("not macOS") unless Obentou::Platform.macos?
    @domain = "obentou.test.hotkeys.#{Process.pid}"
    @foundation = Obentou::Native::CoreFoundation.load
  end

  teardown do
    if @domain
      Open3.capture2e("defaults", "delete", @domain)
      FileUtils.rm_f(File.expand_path("~/Library/Preferences/#{@domain}.plist"))
    end
  end

  def shortcuts = @foundation.input_source_shortcuts(application: @domain)

  def write(*value)
    output, status = Open3.capture2e("defaults", "write", @domain, "AppleSymbolicHotKeys", *value)
    assert_true status.success?, output
  end

  def write_hotkeys(hotkeys) = write(dict(hotkeys))

  def dict(entries) = "<dict>#{entries.map { |key, value| "<key>#{key}</key>#{value}" }.join}</dict>"

  def integers(numbers) = numbers.map { |number| "<integer>#{number}</integer>" }.join

  def value(content) = dict("parameters" => "<array>#{content}</array>", "type" => "<string>standard</string>")

  def hotkey(parameters, enabled: "<true/>") = dict("enabled" => enabled, "value" => value(integers(parameters)))

  test "there are no shortcuts without the setting" do
    assert_equal [], shortcuts
  end

  test "reads the shortcuts of the previous and the next input source" do
    write_hotkeys("61" => hotkey(NEXT), "60" => hotkey(PREVIOUS), "64" => hotkey([32, 49, 1_048_576]))
    assert_equal [PREVIOUS, NEXT], shortcuts
  end

  data("boolean" => ["<true/>", "<false/>"], "integer" => ["<integer>1</integer>", "<integer>0</integer>"])
  test "leaves out a shortcut that is not enabled" do |(on, off)|
    write_hotkeys("60" => hotkey(PREVIOUS, enabled: off), "61" => hotkey(NEXT, enabled: on))
    assert_equal [NEXT], shortcuts
  end

  test "a setting that is no dictionary has no shortcuts" do
    write("-string", "damaged")
    assert_equal [], shortcuts
  end

  enabled = "<key>enabled</key><true/>"
  value = "<key>value</key><dict><key>parameters</key>" \
          "<array><integer>32</integer><integer>49</integer><integer>262144</integer></array></dict>"
  data("text as entry" => "<string>damaged</string>",
       "empty entry" => "<dict/>",
       "no enabled" => "<dict>#{value}</dict>",
       "text as enabled" => "<dict><key>enabled</key><string>1</string>#{value}</dict>",
       "no value" => "<dict>#{enabled}</dict>",
       "text as value" => "<dict>#{enabled}<key>value</key><string>damaged</string></dict>",
       "no parameters" => "<dict>#{enabled}<key>value</key><dict/></dict>",
       "text as parameters" => "<dict>#{enabled}#{value.sub(/<array>.*<.array>/, "<string>1</string>")}</dict>")
  test "leaves out a damaged entry" do |entry|
    write_hotkeys("60" => entry, "61" => hotkey(NEXT))
    assert_equal [NEXT], shortcuts
  end

  data("two" => "<integer>32</integer><integer>49</integer>",
       "text" => "<integer>32</integer><string>49</string><integer>262144</integer>",
       "boolean" => "<integer>32</integer><integer>49</integer><true/>",
       "none" => "")
  test "leaves out an entry with damaged parameters" do |content|
    write_hotkeys("60" => dict("enabled" => "<true/>", "value" => value(content)), "61" => hotkey(NEXT))
    assert_equal [NEXT], shortcuts
  end

  test "sees shortcuts that another process changes" do
    write_hotkeys("61" => hotkey(NEXT))
    before = shortcuts
    write_hotkeys("61" => hotkey(PREVIOUS))
    changed = shortcuts
    write_hotkeys("61" => hotkey(PREVIOUS, enabled: "<false/>"))
    assert_equal [[NEXT], [PREVIOUS], []], [before, changed, shortcuts]
  end

  test "reads the shortcuts of this computer" do
    shortcuts = @foundation.input_source_shortcuts
    assert_kind_of Array, shortcuts
    assert_true(shortcuts.all? { |shortcut| shortcut.size == 3 && shortcut.all?(Integer) })
  end
end
