# obentou 🍱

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
- **Ruby all the way.** Settings, key bindings, hooks and timers are Ruby code that you can reload while it runs.
- **The rest.** Scrollback that rewraps, mouse support, hyperlinks, bracketed paste, input methods and synchronized
  updates.

## Installation

Ruby 3.3 or newer, and the system libraries:

| System           | Command                                                                           |
| ---------------- | --------------------------------------------------------------------------------- |
| macOS (Homebrew) | `brew install sdl2 freetype harfbuzz sdl2_image`                                  |
| macOS (MacPorts) | `sudo port install libsdl2 freetype harfbuzz libsdl2_image`                       |
| openSUSE         | `sudo zypper install libSDL2-2_0-0 libfreetype6 libharfbuzz0 libSDL2_image-2_0-0` |
| FreeBSD          | `sudo pkg install sdl2 freetype2 harfbuzz sdl2_image`                             |
| OpenBSD          | `doas pkg_add sdl2 harfbuzz sdl2-image`                                           |
| NetBSD           | `sudo pkgin install SDL2 freetype2 harfbuzz SDL2_image`                           |
| DragonFly BSD    | `sudo pkg install sdl2 freetype2 harfbuzz`                                        |

HarfBuzz (ligatures, joined emoji) and SDL2_image (JPEG, WebP and others, and large PNG files) are optional; DragonFly
BSD has no package of SDL2_image. Without it, PNG files that are larger than a 4K picture are refused. On Linux and BSD,
fontconfig finds the fonts.

```sh
git clone https://github.com/kaiquekandykoga/obentou.git
cd obentou
bundle install
exe/obentou doctor   # checks the libraries and the graphics driver
exe/obentou
```

## Usage

```sh
obentou                      # your login shell
obentou -e htop              # another program
obentou -e ls -la            # everything after the program belongs to it
obentou --config other.rb    # another configuration
obentou --font-size 13.5     # another size, in points
obentou icat picture.png     # show an image, inside the terminal
```

| Action                   | macOS                  | Linux and BSD                     |
| ------------------------ | ---------------------- | --------------------------------- |
| Copy, paste              | `cmd+c`, `cmd+v`       | `ctrl+shift+c`, `ctrl+shift+v`    |
| Font size                | `cmd` with `+` `-` `0` | `ctrl` with `+` `-` `0`           |
| Clear                    | `cmd+k`                | `ctrl+shift+k`                    |
| Reload the configuration | `cmd+shift+r`          | `ctrl+shift+r`                    |
| Full screen              | `ctrl+cmd+f`           | `f11`                             |
| Quit                     | `cmd+q`                | `ctrl+shift+q`                    |
| Open a link              | `cmd+click`            | `ctrl+click`                      |
| Scroll                   | `shift+pageup`, `shift+pagedown`, `shift+home`, `shift+end` | the same     |

## Configuration and scripting

The file is `~/.config/obentou/config.rb`. A mistake in it is reported with its line number. It can require other files
next to it, which are read again too when you reload it.

```ruby
Obentou.configure do |config|
  config.font "JetBrains Mono", size: 14, ligatures: true
  config.theme :gruvbox
  config.colors background: "#101010"

  config.bind "ctrl+shift+l", :clear
  config.bind("ctrl+shift+g") { |terminal| terminal.send_text("git status\n") }

  config.on(:title) { |terminal, title| puts title }
  config.every(60) { |terminal| terminal.display("tick\r\n") }
end
```

The default theme is `:light`. The others are `:obentou` (dark), `:solarized_dark` and `:gruvbox`.

See [`examples/config.rb`](examples/config.rb) for all settings.

- **Events** for `config.on`: `start`, `exit`, `title`, `bell`, `cwd`, `resize`, `focus`, `blur` and `output`,
  as symbols or strings.
- **Actions** for `config.bind`: `copy`, `paste`, `clear`, `quit`, `reload_config`, `increase_font_size`,
  `decrease_font_size`, `reset_font_size`, `scroll_page_up`, `scroll_page_down`, `scroll_to_top`, `scroll_to_bottom`
  and `toggle_fullscreen`.
- **The terminal object** also has `send_text`, `display`, `show_image`, `screenshot`, `text`, `selection`, `cursor`,
  `cwd`, `theme=`, `font_size=`, `after` and [more](lib/obentou/api.rb).

## Limits

There are no tabs or splits: use tmux or your window manager. Right-to-left text is not reordered. The kitty keyboard
protocol is not supported, and neither are animation commands, Unicode placeholders, relative placements and shared
memory transfers of the kitty graphics protocol.

## Development

```sh
bundle exec rake        # tests and lint
bundle exec rake test:unit
```

Integration tests draw in a hidden window and check the pixels. They are skipped when there is no display, unless
`OBENTOU_REQUIRE_DISPLAY=1` is set. [`AGENTS.md`](AGENTS.md) explains the architecture and how work is done here.

## License

[BSD 3-Clause](LICENSE)
