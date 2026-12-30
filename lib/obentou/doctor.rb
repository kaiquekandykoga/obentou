# frozen_string_literal: true

module Obentou
  # Checks what the terminal needs from the system.
  class Doctor
    LIBRARIES = [
      ["SDL2", true, "window and input"], ["FreeType", true, "text"],
      ["HarfBuzz", false, "ligatures and joined emoji"], ["SDL2_image", false, "JPEG, WebP, large PNG and other images"]
    ].freeze

    def initialize(output, environment: ENV, tmux: Tmux)
      @output = output
      @environment = environment
      @tmux = tmux
    end

    # Returns 0 when everything required works.
    def run
      @output.puts "obentou #{VERSION}, Ruby #{RUBY_VERSION}, #{RUBY_PLATFORM} (#{Platform.current})"
      libraries = [Native::Sdl::LIBRARY, Native::FreeType::LIBRARY, Native::HarfBuzz::LIBRARY,
                   Native::SdlImage::LIBRARY]
      found = libraries.zip(LIBRARIES).map { |library, (name, required, use)| check(library, name, required, use) }
      works = found.all? && check_graphics
      check_tmux
      works ? 0 : 1
    end

    private

    def check(library, name, required, use)
      library.open
      report("ok", name, use)
    rescue Native::MissingLibrary => e
      report(required ? "MISSING" : "optional", name, "#{use}; #{e.message}")
      !required
    end

    def check_graphics
      window = Window.new(width: 64, height: 64, title: "obentou", hidden: true)
      Native::Gl.load
      report("ok", "OpenGL", "#{gl_string(:VERSION_STRING)}, #{gl_string(:RENDERER)}")
      report("ok", "Font", Font::Locator.new.then { |fonts| fonts.family(fonts.default_family).first.path })
    rescue Error => e
      report("FAILED", "Graphics", e.message)
      false
    ensure
      window&.close
    end

    # The terminal works without it: nothing here changes the result.
    def check_tmux
      server = @tmux.server(@environment)
      pane = @tmux.pane(@environment) if server
      Tmux::Check.new(server || @tmux.default_server(@environment), pane).run do |state, detail|
        report(state, "tmux", detail)
      end
    end

    def gl_string(name) = Native::Gl.get_string(Native::Gl.const_get(name)).to_s

    def report(state, name, detail)
      @output.puts format("  %-10<state>s%-12<name>s%<detail>s", state:, name:, detail:)
      true
    end
  end
end
