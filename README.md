# obentou 🍱

[![Gem Version](https://badge.fury.io/rb/obentou.svg)](https://rubygems.org/gems/obentou)

A terminal emulator written, configured and scripted in Ruby. It draws with the GPU and runs on macOS, Linux and BSD.

There is no C extension and only one runtime gem, [`fiddle`](https://github.com/ruby/fiddle), which comes with Ruby.
Ruby talks directly to SDL2, OpenGL and FreeType.

## Features

- **GPU rendering and low latency.** OpenGL 3.3 with instanced drawing and a glyph atlas. Only lines that changed are
  built again, and a frame is shown as soon as it is ready.
- **Rich typography and color.** True color, bold, italic, faint, blinking text, five underline shapes with their own
  color, strikethrough and overline. Font fallback, color emoji, ligatures, wide characters, and box drawing that
  always connects.
- **Inline graphics and media.** The kitty, iTerm2 and sixel protocols, PNG, and animated GIF.
- **Ruby all the way.** Settings, key bindings, hooks and timers are Ruby code. Save the file, and the terminal follows.
- **Find and act with the keyboard.** Search the scrollback, also with regular expressions. Hints put a label on every
  link, path, git hash and IP address: type it to open or copy.
- **Knows your commands.** Jump from prompt to prompt, copy the output of a command, see its exit status and duration,
  click to move the cursor, and get a notification when a long one ends.
- **A command palette.** Find every action, your own commands and what you ran before with a few letters. Scripts can
  show lists of their own to pick from, and a status bar.
- **Remote control.** Programs inside the terminal can type, read the screen and change its looks through a socket that
  only you can open. It is off until you turn it on.
- **Opens as you left it.** The size and place of the window, the text with its scrollback, and the directory of the
  shell come back.
- **The rest.** Scrollback that rewraps, mouse support, hyperlinks, input methods, synchronized updates, the kitty
  keyboard protocol, progress bars, a theme that follows the system, and questions before a risky paste or quit.

## Installation

```sh
curl -fsSL https://raw.githubusercontent.com/kaiquekandykoga/obentou/master/install.sh | sh
```

The same command updates obentou. On macOS it installs `Obentou.app`, on Linux and BSD an entry in the menu of
applications, and everywhere the command `obentou`.

With Ruby 3.3 or newer and the [system libraries](doc/USAGE.md#system-libraries), there is also a gem, which gives you
only the command:

```sh
gem install obentou
```

The guide tells [more about the installation](doc/USAGE.md#installing-it), also from source, and how to remove it.

## Example

The configuration is Ruby, in `~/.config/obentou/config.rb`:

```ruby
Obentou.configure do |config|
  config.font "JetBrains Mono", size: 20
  config.theme light: :light, dark: :obentou # follows the system

  config.bind("ctrl+shift+g") { |terminal| terminal.send_text("git status\n") }

  config.on(:command_finished) do |terminal, command|
    terminal.notify("#{command.text} failed") if command.failed? && command.duration > 10
  end
end
```

Commands need the [shell integration](doc/USAGE.md#shell-integration), one line in the file of your shell. See
[`examples/config.rb`](examples/config.rb) for more.

## Documentation

- [Usage](doc/USAGE.md): a practical guide to the installation, the keys, the configuration, scripts and remote control.
- [Reference](doc/REFERENCE.md): every option, setting, event, action and method.
- [Limits](doc/USAGE.md#limits): what obentou does not do.

## Development

```sh
bundle exec rake        # tests and lint
bundle exec rake test:unit
```

Integration tests draw in a hidden window and check the pixels. They are skipped when there is no display, unless
`OBENTOU_REQUIRE_DISPLAY=1` is set. [`AGENTS.md`](AGENTS.md) explains the architecture and how work is done here.

### Releases

On a clean `master` that is pushed, one command runs the tests, raises the version, commits and pushes:

```sh
bundle exec rake release:patch      # 0.1.0 to 0.1.1; or release:minor, release:major
```

GitHub does the rest. Whenever `master` has a version that is not released on GitHub or not on
[RubyGems.org](https://rubygems.org/gems/obentou), it runs the tests. When they pass, it makes the tag, publishes the
release and pushes the gem. RubyGems.org knows the workflow by
[trusted publishing](https://guides.rubygems.org/trusted-publishing/), so no API key is stored. When something failed,
run the workflow "Release" again from the Actions tab.

## License

[BSD 3-Clause](LICENSE)
