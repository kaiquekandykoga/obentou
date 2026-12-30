# Reference

Every option, setting, event and method. For a guide with examples, see [usage](USAGE.md).

- [Command line](#command-line)
- [Keys](#keys)
- [Settings](#settings)
- [Scripting settings](#scripting-settings)
- [Events](#events)
- [Actions](#actions)
- [The terminal object](#the-terminal-object)
- [Commands of the shell](#commands-of-the-shell)
- [Themes and colors](#themes-and-colors)
- [Remote control](#remote-control)
- [Files and variables](#files-and-variables)

## Command line

### `obentou [options] [--] [command]`

Opens a window with your login shell, or with the command. The first word that is not an option starts the command, and
everything after it belongs to the command.

| Option | Description |
| --- | --- |
| `-c`, `--config FILE` | Reads this configuration file. One that cannot be read is an error. |
| `--no-config` | Reads no configuration file. |
| `--font-size SIZE` | The size of the font in points, from 4 to 200. It wins over the configuration. |
| `-e` | Runs the command that follows. The same as giving the command alone. |
| `-v`, `--version` | Shows the version. |
| `-h`, `--help` | Shows the help. |

The exit status is the one of the program that ran in the window, 1 after an error, and 2 after a mistake in the options.

### Other commands

| Command | Description |
| --- | --- |
| `obentou icat FILE...` | Shows images, inside the terminal. A file can have up to 48 MB. The exit status is 1 when one of them could not be shown. Inside tmux, this needs its option `allow-passthrough`. |
| `obentou shell-integration SHELL` | Prints what `zsh` or `bash` has to run to mark prompts and commands. For `fish`, which does it by itself, only a comment. |
| `obentou tmux-config` | Prints the lines that [tmux](USAGE.md#tmux) needs in `~/.tmux.conf`. Loading them again changes nothing. |
| `obentou @ COMMAND` | Controls the terminal, inside it. See [remote control](#remote-control). |
| `obentou doctor` | Checks the system libraries, the graphics driver and the font. The exit status is 1 when something required is missing. Also shows what the settings of tmux lack. |

## Keys

### Default bindings

| Action | macOS | Linux and BSD |
| --- | --- | --- |
| `copy` | `cmd+c` | `ctrl+shift+c` |
| `paste` | `cmd+v` | `ctrl+shift+v`, `shift+insert` |
| `clear` | `cmd+k` | `ctrl+shift+k` |
| `increase_font_size` | `cmd+=`, `cmd+shift+=`, `cmd+plus` | `ctrl+=`, `ctrl+shift+=`, `ctrl+plus` |
| `decrease_font_size` | `cmd+-` | `ctrl+-` |
| `reset_font_size` | `cmd+0` | `ctrl+0` |
| `reload_config` | `cmd+shift+r` | `ctrl+shift+r` |
| `toggle_fullscreen` | `cmd+ctrl+f` | `f11` |
| `quit` | `cmd+q`, `cmd+w` | `ctrl+shift+q` |
| `command_palette` | `cmd+shift+p` | `ctrl+shift+p` |
| `search` | `cmd+f` | `ctrl+shift+f` |
| `hints` | `cmd+shift+o` | `ctrl+shift+o` |
| `previous_prompt` | `cmd+up` | `ctrl+shift+up` |
| `next_prompt` | `cmd+down` | `ctrl+shift+down` |
| `select_output` | `cmd+shift+a` | `ctrl+shift+a` |
| `copy_output` | `cmd+shift+c` | none |
| `scroll_page_up`, `scroll_page_down` | `shift+pageup`, `shift+pagedown` | the same |
| `scroll_to_top`, `scroll_to_bottom` | `shift+home`, `shift+end` | the same |

### Chords

A chord is any number of modifiers and one key, joined with `+`, as in `"ctrl+shift+l"`. Capitals do not matter.

- **Modifiers:** `shift`, `ctrl` or `control`, `alt`, `option` or `opt`, and `cmd`, `command` or `super`.
- **Named keys:** `enter` or `return`, `esc` or `escape`, `tab`, `backspace`, `delete`, `insert`, `home`, `end`,
  `pageup`, `pagedown`, `up`, `down`, `left`, `right`, `begin`, `space`, `plus`, `minus`, and `f1` to `f24`.
- **Other keys:** their character, as `l` or `=`. The sign that Shift gives works too, as in `"ctrl+?"`.

## Settings

The methods of the `config` that the block of `Obentou.configure` gets. There can be more than one such block. A wrong
value raises an error, which is shown with its line number.

| Setting | Default | Description |
| --- | --- | --- |
| `font(family, size:, line_height:, ligatures:)` | `nil`, `14`, `1.0`, `true` | The name of the font, or `nil` for the one of the system. The size is from 4 to 200 points, the height of a line from 0.5 to 3.0. |
| `theme(name)` or `theme(light:, dark:)` | `:light` | One [theme](#themes-and-colors), or two that follow the system. |
| `colors(**changes)` | none | Changes [colors](#themes-and-colors) of the theme by their name. |
| `window(columns:, rows:, padding:)` | `100`, `30`, `8` | The size of a new window in cells, up to 1000 each, and the space around them, up to 200. |
| `cursor(shape, blink:)` | `:block`, `true` | `:block`, `:underline` or `:bar`. |
| `scrollback(lines)` | `10_000` | How many lines the history keeps, up to 10 million. |
| `shell(program, *arguments)` | the login shell | The program to run. In place of `program`, an array has the program and the name that it is told. |
| `env(variables)` | none | Variables for the program, as in `env("EDITOR" => "vim")`. One that is `nil` is removed. Several calls add up. |
| `performance(max_fps:, vsync:)` | `120`, `false` | The most frames in a second, from 1 to 1000. Without `vsync`, a frame is shown as soon as it is ready. |
| `option_as_alt(enabled)` | `false` on macOS, otherwise `true` | Whether Option is Alt for programs. Otherwise it types characters such as "é" and "€". |
| `copy_on_select(enabled)` | `false` | Copies what you select. |
| `notifications(when:, after:)` | `:unfocused`, `10` | When programs can show notifications: `:unfocused`, `:always` or `:never`. `after` is how many seconds a command has to take for one at its end, or `nil` for none. |
| `command_marks(enabled)` | `true` | Shows the exit status and the duration of commands beside the prompts. |
| `confirm_paste(enabled)` | `true` | Asks before several lines go to a program that could run them at once. |
| `confirm_quit(enabled)` | `true` | Asks before the window closes while a program runs in the shell. |
| `restore_session(enabled)` | `true` | [Opens as the last window was closed](USAGE.md#opening-it-again). `false` keeps no text. |
| `remote_control(enabled)` | `false` | Lets other programs [control the terminal](#remote-control). |

## Scripting settings

More methods of `config`. The blocks get [the terminal object](#the-terminal-object). An error in a block is reported,
and the terminal goes on.

| Setting | Description |
| --- | --- |
| `bind(chord, action)` or `bind(chord) { \|terminal\| ... }` | Runs an [action](#actions), or the block, when the [chord](#chords) is pressed. |
| `unbind(chord)` | Removes a binding, so that the program gets the key. |
| `on(event) { \|terminal, ...\| ... }` | Runs the block on every [event](#events). Several blocks for one event all run. |
| `every(seconds) { \|terminal\| ... }` | Runs the block again and again, with a pause of so many seconds. |
| `hint(pattern) { \|terminal, text\| ... }` | Lets the hints find what matches a regular expression. Without a block, the text is copied. |
| `command(name) { \|terminal\| ... }` | Adds an entry to the command palette. The last one with the same name counts. |
| `status_bar { \|terminal\| ... }` | Adds a row below the terminal, with the first line of the text that the block returns. |

## Events

For `config.on`, as symbols or strings. The block gets the terminal, and then these arguments:

| Event | Arguments | When |
| --- | --- | --- |
| `start` | | The window is open and the program has started. |
| `exit` | | The terminal is about to close. |
| `title` | the title | A program has changed the title. |
| `bell` | | A program rings the bell. |
| `cwd` | the path | The shell tells another directory. |
| `resize` | the columns, the rows | The grid has another size. |
| `focus`, `blur` | | The window gets or loses the focus. |
| `output` | the bytes | The program has written something. This can be often, so be quick. |
| `notification` | the title, the body | A program wants to show a notification. |
| `command_started`, `command_finished` | the [command](#commands-of-the-shell) | The shell runs a command, or it has ended. Needs the [shell integration](USAGE.md#shell-integration). |

## Actions

For `config.bind`, as symbols or strings. All but `command_palette` are in the command palette too.

| Action | Description |
| --- | --- |
| `copy` | Copies the selection. |
| `paste` | Pastes the clipboard. |
| `clear` | Removes everything but the line of the cursor. In [tmux](USAGE.md#tmux), removes the history of the pane. Does nothing while another program uses the full screen. |
| `quit` | Closes the window, after a question when a program still runs. |
| `reload_config` | Reads the configuration again. |
| `increase_font_size`, `decrease_font_size` | Changes the size of the font by one point. |
| `reset_font_size` | Goes back to the size of the configuration. |
| `scroll_page_up`, `scroll_page_down` | Scrolls by a page. |
| `scroll_to_top`, `scroll_to_bottom` | Goes to the beginning or the end of the history. |
| `toggle_fullscreen` | Enters or leaves the full screen. |
| `search` | Searches the scrollback, or that of the active pane of tmux. |
| `hints` | Puts labels on links, paths, git hashes, IP addresses and what `config.hint` adds. |
| `previous_prompt`, `next_prompt` | Goes to another prompt, also in the active pane of tmux. |
| `tmux_sessions` | Lists the windows and panes of tmux to go to, or the sessions to attach to. |
| `select_output`, `copy_output` | Selects or copies the output of the last command that has ended. |
| `command_palette` | Opens the command palette. |

The prompts and the output need the [shell integration](USAGE.md#shell-integration).

## The terminal object

What the blocks of a configuration get. Every [action](#actions) is a method of it too, with one difference:
`terminal.quit` closes the window without a question.

### The program

| Method | Description |
| --- | --- |
| `send_text(text)` | Sends text as if it was typed. |
| `paste(text = nil)` | Pastes a text without its control characters, or the clipboard. Only the clipboard leads to the question of `confirm_paste`. |
| `paste_path(path)` | Pastes the path of a file, quoted for the shell. |

### The screen

| Method | Description |
| --- | --- |
| `display(text)` | Shows text, also with escape sequences, without sending it to the program. |
| `show_image(path)` | Shows an image. One that is wider than the screen becomes smaller. |
| `text` | The text that is visible. |
| `cursor` | The column and the row of the cursor, both from 0. |
| `cols`, `rows` | The size of the grid. |
| `title` | The title that the program has set. |
| `cwd` | The directory of the shell, or `nil` when it does not tell. |
| `scroll(lines)` | Scrolls. Positive numbers go back in the history. |
| `screenshot(path)` | Saves what the window shows as a PNG file. |

What `display` and `show_image` show while a full-screen program such as tmux or vim runs appears when it ends. `notify`
is seen at once.

### Commands, lists and the clipboard

| Method | Description |
| --- | --- |
| `commands` | The [commands](#commands-of-the-shell) that are still in the history, and the last 100 in panes of tmux, oldest first. |
| `last_command` | The newest one, or `nil`. |
| `choose(items, title: "Choose") { \|item\| ... }` | Shows a list, and runs the block with the item that the user picks. Nothing happens when the list is empty or the user leaves it. |
| `selection` | The selected text, or `nil`. |
| `copy(text = selection)` | Copies a text, or the selection. |

### Looks

| Method | Description |
| --- | --- |
| `font_size`, `font_size=` | The size of the font in points. A new one is kept between 4 and 200. |
| `theme=` | Shows another [theme](#themes-and-colors), by its name. `config.colors` still counts. |

### The application

| Method | Description |
| --- | --- |
| `after(seconds) { \|terminal\| ... }` | Runs the block once, after so many seconds. |
| `notify(body, title: "obentou")` | Shows a notification of the desktop, whatever `config.notifications` says. When there are many, some are dropped. |
| `open_link(address)` | Opens an address or a file with the program that the system has for it. |

## Commands of the shell

What `terminal.commands`, `terminal.last_command` and two [events](#events) give. They need the
[shell integration](USAGE.md#shell-integration).

| Method | Description |
| --- | --- |
| `text` | What was typed, in one line. `nil` when its beginning is gone. |
| `output` | What is left of the output, or `nil`. |
| `exit_status` | `nil` while it runs, and when the shell does not tell. |
| `failed?` | Whether it has ended with another status than 0. |
| `running?` | Whether it still runs. |
| `duration` | Seconds, up to now while it runs. |
| `started_at` | The `Time` when it began. |
| `cwd` | The directory in which it began, or `nil` when the shell does not tell. |
| `pane` | The pane of tmux in which it ran, such as `"%3"`, or `nil`. |

Of a command in [tmux](USAGE.md#tmux), only tmux has the `output`: here it is `nil`. One whose shell was replaced or
killed seems to run on.

`text` and `output` are read from the screen and the history when you ask for them. Any program can write what looks
like a command, so never run the text of one.

## Themes and colors

The themes are `light`, `obentou` (dark), `solarized_dark` and `gruvbox`. `Obentou::Theme.names` has them as symbols.

`config.colors` knows these names:

- `foreground`, `background`, `cursor` and `selection`;
- `black`, `red`, `green`, `yellow`, `blue`, `magenta`, `cyan` and `white`;
- the same eight with `bright_` before them, as in `bright_blue`.

A color is `"#rrggbb"` or `"#rgb"`, `"rgb:rr/gg/bb"`, a name of X11 such as `"tomato"`, or a number such as `0xc45a10`.

## Remote control

It needs `config.remote_control true`. Read [what that allows](USAGE.md#remote-control) before you turn it on.

### `obentou @ COMMAND`

| Command | Arguments in JSON | Description |
| --- | --- | --- |
| `send-text TEXT` | `text` | Types a text. On the command line, `\n`, `\r`, `\t`, `\e` and `\\` stand for a line break, return, tab, escape and one backslash. |
| `get-text` | `source`: `screen`, `last-output` or `selection` | Prints what the screen shows. With `--last-output`, the output of the last command that has ended, and with `--selection`, the selected text. |
| `list-commands` | | Prints what has run in the shell, as one JSON object per line. |
| `set-theme NAME` | `name` | Changes the colors. |
| `set-font-size SIZE` | `size` | Changes the size of the font. |
| `notify TEXT` | `text`, `title` | Shows a notification of the desktop. `--title TITLE` gives it a title. |
| `clear` | | Removes everything but the current line. |
| `screenshot FILE` | `path`, which has to be absolute | Saves what the window shows as a PNG file. |

`source` and `title` are optional. The objects of `list-commands` have `text`, `exit_status`, `running`, `failed`,
`duration`, `started_at`, `cwd` and `pane`.

### The socket

The variable `OBENTOU_SOCKET` has the path of a Unix socket. A request is a JSON object on one line, with a `command`
and, when it needs them, its `arguments`:

```json
{"command":"set-theme","arguments":{"name":"gruvbox"}}
```

So is the answer. `result` is a text for `get-text`, an array for `list-commands`, and otherwise `null`:

```json
{"ok":true,"result":null}
```

```json
{"ok":false,"error":"unknown theme: sushi (known: obentou, light, solarized_dark, gruvbox)"}
```

- A connection can send several requests, one after another.
- A request has at most 1 MB, and has to be sent within 10 seconds.
- There can be 16 connections at the same time. One that is silent for 30 seconds is closed.

## Files and variables

| File | Description |
| --- | --- |
| `~/.config/obentou/config.rb` | The configuration. With `XDG_CONFIG_HOME`, `$XDG_CONFIG_HOME/obentou/config.rb`. |
| `~/.local/state/obentou/session.json` | The last window that was closed, with its text and the name of its tmux session. With `XDG_STATE_HOME`, `$XDG_STATE_HOME/obentou/session.json`. |
| `~/Library/Logs/obentou.log` | What the app for macOS reports. |

Programs in the terminal get these variables, unless `config.env` changes them:

| Variable | Value |
| --- | --- |
| `TERM` | `xterm-256color` |
| `COLORTERM` | `truecolor` |
| `TERM_PROGRAM` | `obentou` |
| `TERM_PROGRAM_VERSION` | The version of obentou. |
| `OBENTOU_SOCKET` | Where the [socket](#the-socket) is, or would be while remote control is off. In a pane of tmux it can be that of an earlier window: `obentou @` finds the right one. |
| `LANG` | `en_US.UTF-8`, only when neither `LANG`, `LC_ALL` nor `LC_CTYPE` is set. |

The installer reads `OBENTOU_REF`, a branch, tag or commit, and `OBENTOU_RUBY`, the Ruby to use.
