# AGENTS.md

Guidance for coding agents in this repository. `CLAUDE.md` is a symbolic link to this file: edit only `AGENTS.md`.

obentou is a GPU-accelerated terminal emulator in Ruby for macOS, Linux and BSD.

## How work is done

The main agent plans. Sub-agents change code.

1. **Plan (main agent).** Read the code involved. Write down the behaviour to add or fix, the tests that will prove it,
   the files involved and their owner from the table below.
2. **Hand off (main agent).** Give each part to the sub-agent that owns the files. The sub-agent does not see the
   conversation, so the handoff has to contain the goal, the expected behaviour, the files, the tests and the limits.
   The main agent does not edit `lib/`, `bin/` or `test/` itself.
3. **Implement (sub-agent).** Follow the TDD cycle below and report back what changed and what the tests say.
4. **Verify (main agent).** Read the diff, run `bundle exec rake`, and hand defects back to the same sub-agent.

| Sub-agent           | Owns                                                                                                                                                                                                      |
| ------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `terminal-engineer` | Emulation: `parser`, `terminal`, `terminal/` without graphics, `screen`, `screen/`, `command`, `line`, `reflow`, `sgr`, `width`                                                                           |
| `graphics-engineer` | Inline images: `graphics/`, `terminal/graphics_protocols`                                                                                                                                                 |
| `renderer-engineer` | GPU, fonts and C libraries: `gpu/`, `font/`, `native/`, `window`, `window/`, `appearance`, `platform`                                                                                                     |
| `app-engineer`      | Program and user: `app`, `session`, `input/`, `config`, `config_watch`, `api`, `cli`, `doctor`, `theme`, `theme_switch`, `alerts`, `notifier`, `remote_control`, `saved_state`, `tmux`, `shell_integration/`, `examples/`, `install.sh`, `script/` |

They are defined in `.claude/agents/`. Tests belong to the owner of the code they test. When a change crosses a
border, hand it off in order of dependency: emulation, graphics, renderer, application. Parts that share no files can
be done at the same time.

## TDD

Every change of behaviour follows this cycle:

1. **Red.** Write a test and run it. It has to fail, and for the expected reason.
2. **Green.** Write the simplest code that makes it pass.
3. **Refactor.** Clean up while the tests stay green.

A bug fix starts with a test that reproduces the bug. Never weaken or delete a test to make it pass.

- Tests use `test-unit`: `class FooTest < Test::Unit::TestCase`, `test "says what it does" do`, and `data` for tables.
- `test/unit` needs no display, no PTY and no native library. Use small fakes, as in `row_builder_test.rb`.
- `test/integration` uses real fonts, windows and programs. Never let such a test wait forever.
- The user works on this computer meanwhile. Whatever an agent runs, also a script of its own or `bin/obentou`, must not
  show a window, take the focus, send keys or clicks to the system, or touch the clipboard and the notifications. Open
  windows with `hidden: true`, and look at `Renderer#capture` instead of the screen. When only a visible window can
  prove something, leave that check to the user and say so.

## Commands

```sh
bundle exec rake                                        # everything that has to pass
bundle exec rake test:unit
bundle exec ruby -Itest test/unit/parser_test.rb        # one file
bundle exec ruby -Itest test/unit/parser_test.rb -n /UTF-8/
bundle exec rubocop -a
bin/obentou doctor
bundle exec rake release:minor                          # publishes a version: only when the user asks for it
```

A new version in `lib/obentou/version.rb` is published on GitHub and RubyGems.org as soon as it reaches `master`, so
change it only for a release. Never run `rake release` without a level: that is the step of the workflow that pushes the
gem.

## Architecture

```
PTY --> Session --> Parser --> Terminal --> Screen --> RowBuilder --> Renderer --> Window
        (threads)   (syntax)   (meaning)    (cells)    (rectangles)   (OpenGL)     (SDL2)
```

- `Parser` knows the syntax of escape sequences, `Terminal` what they mean, `Screen` how the grid changes. None of them
  knows about windows, fonts or processes.
- Cells are parallel arrays in `Line`: characters (codepoints, or strings for clusters) and shared `Style` objects.
- `Line#cache` holds the packed geometry of a row. Every method that changes a line has to clear it.
- Rows are counted from the top of the screen, except in placements and selections: those use absolute line numbers
  (`Screen#base`) and so follow their text.
- At most one `Input::Dialog` (search, hints, a list such as the command palette, a question) is open. It gets all keys,
  and the program none. The renderer draws it, and everything else over the cells, from the fields of `Gpu::View`.
- Only the main thread touches the terminal and the window. The threads of `Session` and `RemoteControl::Server` only
  move bytes and wake it up.
- `Tmux` asks a tmux through its commands, which takes time: `App::TmuxLink` does it in the background. Tests use a
  private server (`test/private_tmux.rb`), and never the one of the user.
- `SavedState` is the file that lets a window open as the last one was closed. Tests give it a temporary path.
- Scripts get `Api` and `Api::Command`, never `Terminal` or the internal `Command`. The text of a command is read from
  the screen when it is asked for, and not kept.

## Rules

- **Dependencies.** `fiddle` is the only runtime gem. Do not add gems or C extensions. HarfBuzz and SDL2_image are
  optional: everything has to work without them.
- **Ruby.** 3.3 or newer. Standard Ruby style, checked by RuboCop. Small objects, `Data` for values, and names instead
  of comments. Comments explain why.
- **Hot paths.** `Parser`, `Screen#write`, `Line` and `RowBuilder` run for every character. Avoid allocations there.
- **Untrusted input.** Any program, or file shown with `cat`, can send any sequence. Limit sizes and counts, never
  reveal the clipboard, never run anything, and never raise from a sequence. No sequence can reach the remote control.
- **Global lock.** SDL functions release Ruby's global lock, since SDL calls back into Ruby while it holds its own lock.
  Holding both freezes the program (see `test/integration/window_test.rb`). OpenGL and font calls keep it, as they are
  short.
- **Portability.** Ask `Platform`, not `RUBY_PLATFORM`. Library names and font paths differ between systems, and record
  layouts between word sizes: let Fiddle compute them.
