# obentou 🍱

[![Gem Version](https://badge.fury.io/rb/obentou.svg)](https://rubygems.org/gems/obentou)

A terminal emulator written, configured and scripted in Ruby. It draws with the GPU and runs on macOS, Linux and BSD.

There is no C extension and only one runtime gem, [`fiddle`](https://github.com/ruby/fiddle), which comes with Ruby.
Ruby talks directly to SDL2, OpenGL and FreeType.

## Documentation

- [Features](doc/USAGE.md#features): what obentou can do.
- [Installation](doc/USAGE.md#installing-it): one command, a gem, or from source.
- [Configuration](doc/USAGE.md#configuration): settings, keys and scripts in Ruby, with examples.
- [Usage](doc/USAGE.md): the whole guide, also with the keys, the shell integration and remote control.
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
