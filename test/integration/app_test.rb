# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# Runs the whole application in a hidden window.
class AppTest < Test::Unit::TestCase
  def run_app(*command, &configure)
    config = Obentou::Config.new
    config.shell(*command)
    config.window(columns: 40, rows: 10, padding: 0)
    configure&.call(config)
    config.every(20, &:quit) # Never hang.
    Obentou::App.new(config, hidden: true).run
  rescue Obentou::Native::MissingLibrary, Obentou::Error => e
    raise if ENV["OBENTOU_REQUIRE_DISPLAY"] || !e.message.match?(/SDL|cannot load/)

    omit(e.message)
  end

  def push_event(type, layout, value)
    Obentou::Native::Sdl.push_event([type, value].pack("L#{layout}").ljust(Obentou::Window::EVENT_SIZE, "\0"))
  end

  test "shows the output of a program and ends with it" do
    text = title = nil
    run_app("/bin/sh", "-c", "printf '\\033]2;lunch\\007hello bento'; sleep 0.3") do |config|
      config.on(:title) { |_, value| title = value }
      config.on(:exit) { |terminal| text = terminal.text }
    end
    assert_equal "lunch", title
    assert_equal "hello bento", text.strip
  end

  test "scripts drive the program" do
    text = nil
    run_app("/bin/cat") do |config|
      config.on(:start) { |terminal| terminal.after(0.2) { terminal.send_text("typed\n") } }
      config.every(0.1) do |terminal|
        next unless terminal.text.scan("typed").size == 2

        text = terminal.text
        terminal.quit
      end
    end
    assert_equal "typed\ntyped", text.strip
  end

  # The keypad and the emoji picker can send text without a key that is known.
  test "text that arrives without a key reaches the program after a key was used" do
    text = nil
    run_app("/bin/cat") do |config|
      config.on(:start) do |terminal|
        terminal.after(0.2) { push_event(Obentou::Window::KEY_DOWN, "@20l", 13) }
        terminal.after(0.4) { push_event(Obentou::Window::TEXT_INPUT, "@12a*", "56") }
        terminal.after(0.8) do
          text = terminal.text
          terminal.quit
        end
      end
    end
    assert_equal "56", text.strip
  end

  test "saves a screenshot" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "shot.png")
      run_app("/bin/sh", "-c", "printf '\\033[41m\\033[2J'; sleep 0.5") do |config|
        config.on(:start) do |terminal|
          terminal.after(0.3) { terminal.screenshot(path) }
        end
      end
      image = Obentou::Graphics::Png.decode(File.binread(path))
      red = Obentou::Theme.default.ansi[1]
      assert_equal [red >> 16, (red >> 8) & 0xFF, red & 0xFF], image.pixels.byteslice(0, 3).bytes
    end
  end

  test "a hook that fails does not stop the terminal" do
    text = nil
    errors = StringIO.new
    original = $stderr
    $stderr = errors
    run_app("/bin/sh", "-c", "sleep 0.1; echo fine") do |config|
      config.on(:start) { raise "oops" }
      config.on(:exit) { |terminal| text = terminal.text }
    end
    assert_equal "fine", text.strip
    assert_match(/oops/, errors.string)
  ensure
    $stderr = original
  end
end
