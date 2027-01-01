# Usage

A practical guide to obentou, from the installation to scripts of your own. For every option, setting, event and
method, see the [reference](REFERENCE.md).

- [Features](#features)
- [Installing it](#installing-it)
- [Starting it](#starting-it)
- [Keys](#keys)
- [Shell integration](#shell-integration)
- [Opening it again](#opening-it-again)
- [Configuration](#configuration)
- [tmux](#tmux)
- [Remote control](#remote-control)
- [Limits](#limits)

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
- **Made for tmux.** Search, prompts and commands of its panes, a selection that stays in one pane, images, and a list
  of its windows to switch to.
- **Opens as you left it.** The size and place of the window, the text with its scrollback, and the directory of the
  shell come back.
- **The rest.** Scrollback that rewraps, mouse support, hyperlinks, input methods, synchronized updates, the kitty
  keyboard protocol, progress bars, a theme that follows the system, and questions before a risky paste or quit.

## Installing it

```sh
curl -fsSL https://raw.githubusercontent.com/kaiquekandykoga/obentou/master/install.sh | sh
```

- **macOS:** `Obentou.app` in `/Applications`, or in `~/Applications` when you cannot write there. What the app reports
  is in `~/Library/Logs/obentou.log`.
- **Linux and BSD:** the program in `~/.local/share/obentou`, and an entry in the menu of applications.
- **Everywhere:** the command `obentou` in `~/.local/bin`.

On macOS, Homebrew installs Ruby and the libraries when they are missing. Without it, and on other systems, the
installer changes nothing until they are there, and says what to install. It never uses `sudo`.

The same command updates obentou when there is something newer, repairs it when something is missing, and otherwise
changes nothing. `OBENTOU_REF` chooses a branch, tag or commit, and `OBENTOU_RUBY` the Ruby to use:

```sh
curl -fsSL https://raw.githubusercontent.com/kaiquekandykoga/obentou/master/install.sh | OBENTOU_REF=my-branch sh
```

To remove obentou, delete these. Your configuration in `~/.config/obentou` stays. The last directory has the text of the
window that you closed last.

```sh
rm -rf /Applications/Obentou.app ~/Library/Logs/obentou.log ~/.local/bin/obentou \
  ~/.local/state/obentou                                                              # macOS
rm -rf ~/.local/share/obentou ~/.local/share/applications/obentou.desktop ~/.local/bin/obentou \
  ~/.local/share/icons/hicolor/scalable/apps/obentou.svg ~/.local/state/obentou       # Linux, BSD
```

### As a gem

With Ruby 3.3 or newer and the [system libraries](#system-libraries):

```sh
gem install obentou
obentou doctor   # checks the libraries and the graphics driver
```

This gives you only the command `obentou`. The app for macOS and the entry in the menu of applications come with the
installer above.

### System libraries

The installer finds out what is missing. For the gem, or to run from source, install them yourself:

| System           | Command                                                                             |
| ---------------- | ----------------------------------------------------------------------------------- |
| macOS (Homebrew) | `brew install sdl2 freetype harfbuzz sdl2_image`                                    |
| macOS (MacPorts) | `sudo port install libsdl2 freetype harfbuzz libsdl2_image`                         |
| Debian, Ubuntu   | `sudo apt-get install libsdl2-2.0-0 libfreetype6 libharfbuzz0b libsdl2-image-2.0-0` |
| Fedora           | `sudo dnf install SDL2 freetype harfbuzz SDL2_image`                                |
| Arch Linux       | `sudo pacman -S sdl2 freetype2 harfbuzz sdl2_image`                                 |
| openSUSE         | `sudo zypper install libSDL2-2_0-0 libfreetype6 libharfbuzz0 libSDL2_image-2_0-0`   |
| FreeBSD          | `sudo pkg install sdl2 freetype2 harfbuzz sdl2_image`                               |
| OpenBSD          | `doas pkg_add sdl2 harfbuzz sdl2-image`                                             |
| NetBSD           | `sudo pkgin install SDL2 freetype2 harfbuzz SDL2_image`                             |
| DragonFly BSD    | `sudo pkg install sdl2 freetype2 harfbuzz`                                          |

HarfBuzz (ligatures, joined emoji) and SDL2_image (JPEG, WebP and others, and large PNG files) are optional; DragonFly
BSD has no package of SDL2_image. Without it, PNG files that are larger than a 4K picture are refused. On Linux and BSD,
fontconfig finds the fonts.

### From source

With Ruby 3.3 or newer and the system libraries:

```sh
git clone https://github.com/kaiquekandykoga/obentou.git
cd obentou
bundle install
bin/obentou doctor   # checks the libraries and the graphics driver
bin/obentou
```

## Starting it

```sh
obentou                      # your login shell
obentou -e htop              # another program
obentou -e ls -la            # everything after the program belongs to it
obentou --config other.rb    # another configuration
obentou --font-size 13.5     # another size, in points
obentou icat picture.png     # show an image, inside the terminal
obentou @ --help             # control the terminal, inside it
```

The reference has [every option](REFERENCE.md#command-line).

## Keys

| Action                   | macOS                  | Linux and BSD                     |
| ------------------------ | ---------------------- | --------------------------------- |
| Copy, paste              | `cmd+c`, `cmd+v`       | `ctrl+shift+c`, `ctrl+shift+v`    |
| Font size                | `cmd` with `+` `-` `0` | `ctrl` with `+` `-` `0`           |
| Clear                    | `cmd+k`                | `ctrl+shift+k`                    |
| Reload the configuration | `cmd+shift+r`          | `ctrl+shift+r`                    |
| Full screen              | `ctrl+cmd+f`           | `f11`                             |
| Quit                     | `cmd+q`                | `ctrl+shift+q`                    |
| Command palette          | `cmd+shift+p`          | `ctrl+shift+p`                    |
| Search                   | `cmd+f`                | `ctrl+shift+f`                    |
| Hints                    | `cmd+shift+o`          | `ctrl+shift+o`                    |
| Previous, next prompt    | `cmd+up`, `cmd+down`   | `ctrl+shift+up`, `ctrl+shift+down` |
| Select the last output   | `cmd+shift+a`          | `ctrl+shift+a`                    |
| Copy the last output     | `cmd+shift+c`          | bind `copy_output`                |
| Open a link              | `cmd+click`            | `ctrl+click`                      |
| Scroll                   | `shift+pageup`, `shift+pagedown`, `shift+home`, `shift+end` | the same     |

The reference has [all of them](REFERENCE.md#default-bindings), and [`config.bind`](#configuration) changes them.
On macOS, the shortcuts that switch the keyboard (the input source) are left to the system.

### Search

While you search, `return` and `up` go to older matches, `shift+return` and `down` to newer ones, and `ctrl+r` turns
regular expressions on and off. `escape` closes the search, the hints, every list and every question.

### The command palette

In the command palette, type a few letters of what you look for, in their order. `up` and `down`, `ctrl+p` and `ctrl+n`,
or the wheel over the list, choose another entry, and `return` runs it. A command that you ran before is only put at the
prompt, so that you can look at it first. One of several lines keeps them if the shell knows what is pasted, as zsh,
fish and new versions of bash do, and becomes one line otherwise.

## Shell integration

Prompts, exit statuses and notifications about commands need a shell that marks them. fish does so by itself from 4.1
on; 4.0 tells neither the text of a command nor what to do with a click. For the others, add a line at the end of the
file; it does nothing in other terminals. It works [inside tmux](#tmux) too.

```sh
eval "$(obentou shell-integration zsh)"     # in ~/.zshrc
eval "$(obentou shell-integration bash)"    # in ~/.bashrc
```

Exit status, duration and output need bash 4.4 or newer: the bash of macOS only marks its prompts.

## Opening it again

obentou opens as it was when you closed it: the size and place of the window, full screen, the size of the font, the
text on the screen and up to 3000 rows above it, and the directory of the shell. This does not happen with a command,
as in `obentou -e htop`.

- **Programs are not started again.** The last screen of one that filled the window, such as tmux or vim, comes back as
  text. Images and the marks of earlier commands do not come back. When the window showed tmux and its session still
  exists, obentou offers to [attach to it again](#tmux).
- **The prompt** of the last shell makes way for that of the new one. When it has several lines, the upper ones stay,
  unless the [shell integration](#shell-integration) marks them.
- **The directory** counts when you open obentou from the desktop. From a shell in a directory other than `/` and your
  home, it starts there. On OpenBSD, NetBSD and DragonFly BSD, the shell has to tell its directory, as
  fish does.
- **Your configuration wins.** After a change of its font size, columns or rows, the window gets the new size.
- **With several windows,** the last one that you close counts. The next window that opens gets its text, and others
  that open meanwhile start fresh.

**The text on your screen is kept in a file**, `~/.local/state/obentou/session.json`, or in `$XDG_STATE_HOME/obentou`.
Only your user can read it, but it has everything that the window showed, also secrets. It is removed when the next
window opens, and written again when that one closes. `config.restore_session false` turns all of this off and deletes
the file the next time that obentou opens or closes.

## Configuration

The file is `~/.config/obentou/config.rb`. A mistake in it is reported with its line number. It can require other files
next to it.

The terminal reads the configuration again when you save it or one of the files that it requires, within about a second.
After a mistake, it shows the message and keeps its settings until you correct it. The key that reloads still works.

The terminal opens in spite of a mistake, and shows the message: with the default settings when the file cannot be
read, with the font of the system when yours is not installed, and with your login shell when the program of
`config.shell` cannot run. On the command line, a `--config` file that cannot be read and a command that cannot run are
still errors.

```ruby
Obentou.configure do |config|
  config.font "JetBrains Mono", size: 20, ligatures: true
  config.theme light: :light, dark: :obentou # follows the system
  config.colors cursor: "#c45a10"

  config.bind "ctrl+shift+l", :clear
  config.bind("ctrl+shift+g") { |terminal| terminal.send_text("git status\n") }

  config.on(:title) { |terminal, title| puts title }
  config.every(60 * 50) { |terminal| terminal.notify("Time for a break") }
end
```

The default theme is `:light`. The others are `:obentou` (dark), `:solarized_dark` and `:gruvbox`. With
`config.theme light: :light, dark: :obentou`, the theme follows the system, and with `config.theme :gruvbox` it stays.

```ruby
config.hint(/BUG-\d+/) { |terminal, text| terminal.open_link("https://bugs.example.com/#{text}") }
config.notifications when: :unfocused, after: 10 # or :always, :never; seconds of a command, or nil
config.command_marks true                        # exit status and duration beside the prompts
config.confirm_paste true                        # before several lines go to a program that could run them
config.confirm_quit true                         # while a program runs in the shell
config.restore_session true                      # open as the last window was closed
config.remote_control false                      # whether other programs can control the terminal
```

See [`examples/config.rb`](../examples/config.rb) for a whole file, and the reference for all
[settings](REFERENCE.md#settings), [events](REFERENCE.md#events) for `config.on` and [actions](REFERENCE.md#actions) for
`config.bind`. Blocks get [the terminal object](REFERENCE.md#the-terminal-object), which can type, read the screen, show
images and more.

### Scripts and commands

With the [shell integration](#shell-integration), scripts know the commands that you run. Without it, there are none.

```ruby
config.on(:command_finished) do |terminal, command|
  terminal.notify("#{command.text} failed") if command.failed? && command.duration > 10
end

config.bind("ctrl+shift+e") do |terminal|
  failed = terminal.commands.reverse.find(&:failed?)
  terminal.copy(failed.output) if failed
end
```

`terminal.commands` has those in the history, oldest first, and `terminal.last_command` is the newest. The reference has
[all that a command tells](REFERENCE.md#commands-of-the-shell). Any program can write what looks like a command, so never
run them.

### Entries and lists of your own

`config.command` adds an entry to the command palette. `terminal.choose` shows a list, and runs the block with the item
that you pick:

```ruby
require "shellwords"

config.command("Open dashboard") { |terminal| terminal.open_link("https://dashboard.example.com") }

config.command("Switch branch") do |terminal|
  command = ["git", "-C", terminal.cwd || Dir.home, "branch", "--format=%(refname:short)"]
  branches = IO.popen(command, err: File::NULL, &:readlines).map(&:chomp)
  terminal.choose(branches, title: "Branch") do |branch|
    terminal.send_text("git switch #{Shellwords.escape(branch)}\n")
  end
end
```

The name of a branch or of a directory can come from somebody else. So `IO.popen` gets an array, which no shell reads,
and `Shellwords.escape` quotes what goes to the shell.

### The status bar

A block gives the text of a row below the terminal:

```ruby
config.status_bar { |terminal| "#{terminal.cwd}  #{Time.now.strftime("%H:%M")}" }
```

It runs once a second, and soon after the directory, the title, a command, the focus, the size or the theme has changed.
The terminal waits for it, so keep it quick. Without a block there is no status bar, and programs get the row.

## tmux

obentou has no tabs or splits, and works together with tmux instead. Once, tell tmux what the terminal can do:

```sh
obentou tmux-config >> ~/.tmux.conf
```

Then load the file with `tmux source-file ~/.tmux.conf`, and detach and attach once. This turns on keys such as
Shift+Enter, hyperlinks, colored and curly underlines, updates without flicker, and images. The features count for every
terminal whose `TERM` is `xterm-256color`: remove what another one that you use does not have. `obentou doctor` shows
what is missing.

The oldest version is tmux 3.3. Hyperlinks and the jump from prompt to prompt need 3.4, keys such as Shift+Enter 3.5, and
the progress bar 3.7.

What works when tmux runs in the window, and not over ssh:

- **Search, clear and prompts.** The keys for the search and the prompts use the copy mode of the active pane, and so
  reach its history. The key that clears removes that history, and the screen too when a shell waits there.
- **Switching.** "Tmux sessions" in the command palette lists all windows and panes. Without tmux in the window, it
  lists the sessions to attach to. For a key: `config.bind "ctrl+shift+j", :tmux_sessions`.
- **Opening it again.** When you close the window, tmux goes on, so there is no question. The next window offers to
  attach to the session. Return attaches, and anything that you type goes to the shell instead.

What works over ssh too:

- **Selecting.** Between panes that are side by side, a selection stays in the one where it began. With Alt, you select
  a rectangle of any cells, in every program. While a program uses the mouse, hold Shift too.
- **Links and hints** go on in the next row of their pane, and end at its border.

With the [shell integration](#shell-integration) in the shells inside tmux, tmux knows the prompts, and obentou the
commands of the panes: their notifications, their entries in the command palette, and
[`terminal.commands`](REFERENCE.md#commands-of-the-shell). tmux only passes on what visible panes tell. For the others
too, use `set -g allow-passthrough all` (tmux 3.4), which also lets programs in hidden panes write to the terminal. fish
does not tell the commands of its panes, and neither does the bash of macOS. bash leaves out the text of a command that
is not in its history, or that repeats the last one while `HISTCONTROL` has `ignoreboth`.

`obentou icat` shows images in panes, of an animation only the first picture. They scroll and move with the text.
`obentou @` finds the window that shows the pane now.

## Remote control

With `config.remote_control true`, programs inside the terminal can control it:

```sh
obentou @ send-text "git status\n"
obentou @ get-text --last-output
obentou @ set-theme gruvbox
```

`obentou @ --help` explains [all commands](REFERENCE.md#remote-control). The last output and the list of commands need the
[shell integration](#shell-integration).

Other languages do not need this command. The variable `OBENTOU_SOCKET` has the path of a Unix socket. A request is a
JSON object on one line, and so is its answer:

```sh
printf '%s\n' '{"command":"set-theme","arguments":{"name":"gruvbox"}}' | nc -U "$OBENTOU_SOCKET"
```

The reference has [the arguments and the answers](REFERENCE.md#the-socket).

**Whoever can write to the socket can type into your shell**, and so do everything that you can do. It is off by
default. Only your user can open the socket, but this means every program that runs as you. Text that a program shows
cannot control the terminal, and nobody can read the clipboard through the socket.

## Limits

There are no tabs or splits: use [tmux](#tmux) or your window manager. Right-to-left text is not reordered. Animation
commands, relative placements and shared memory transfers of the kitty graphics protocol are not supported.
Notifications need `notify-send` on Linux and BSD.
