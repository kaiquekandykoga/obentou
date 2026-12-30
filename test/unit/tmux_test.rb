# frozen_string_literal: true

require "test_helper"
require "socket"
require "timeout"
require "tmpdir"

class TmuxTest < Test::Unit::TestCase
  data(
    "nothing" => ["tmux", %w[-L default]], "a command" => ["tmux attach -t work", %w[-L default]],
    "a path" => ["/opt/local/bin/tmux new", %w[-L default]], "a name" => ["tmux -L lunch new", %w[-L lunch]],
    "a name without a space" => ["tmux -Llunch", %w[-L lunch]], "a socket" => ["tmux -S /tmp/a new", %w[-S /tmp/a]],
    "other options" => ["tmux -2u -f /dev/null -uL lunch new", %w[-L lunch]],
    "a socket and a name" => ["tmux -S /tmp/a -L lunch", %w[-S /tmp/a]],
    "options of the command" => ["tmux capture-pane -S 10", %w[-L default]],
    "a title" => ["tmux: client (/tmp/tmux-1/default)", %w[-S /tmp/tmux-1/default]],
    "a title of FreeBSD" => ["tmux: client (/tmp/a b/x) (tmux)", ["-S", "/tmp/a b/x"]],
    "a title with parentheses" => ["/bin/tmux-3.8: client (/tmp/a (b)/x (c))", ["-S", "/tmp/a (b)/x (c)"]],
    "both" => ["tmux: client (/tmp/a (b)) (tmux)", ["-S", "/tmp/a (b)"]],
    "another version" => ["tmux-3.8 attach", %w[-L default]]
  )
  test "knows the server of a client" do |(command_line, expected)|
    assert_equal expected, Obentou::Tmux.socket_arguments(command_line)
  end

  data("a shell" => "-zsh", "a script" => "/bin/sh /bin/tmux", "a relative" => "tmux-sessions x", "nothing" => "",
       "an editor" => "vim tmux", "another title" => "vim: client (/tmp/x)", "a server" => "tmux: server (/tmp/x)",
       "a title without an end" => "tmux: client (/tmp/x", "a title without a path" => "tmux: client ()",
       "a title of a document" => "vim tmux: client (/tmp/x)")
  test "knows what is no client" do |command_line|
    assert_nil Obentou::Tmux.socket_arguments(command_line)
  end

  # Any program can choose what the system shows for it.
  data("names" => "tmux", "almost titles" => "tmux: client (", "ends" => ") (x", "options" => "tmux -S -L ",
       "colons" => "tmux: client")
  test "a long command line takes no time" do |part|
    Timeout.timeout(2) do
      [part, "tmux: client (#{part}"].each { |text| Obentou::Tmux.socket_arguments(text * 100_000) }
    end
  end

  test "the path of a socket can have spaces" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "a b c")
      UNIXServer.open(path) do
        assert_equal ["-S", path], Obentou::Tmux.socket_arguments("tmux -S #{path} attach -t x")
      end
    end
  end

  data("nil" => nil, "empty" => "", "unknown" => "/dev/nope", "an option" => "-x", "no text" => "a\0b")
  test "there is no client on a terminal that does not exist" do |tty|
    assert_nil Obentou::Tmux.client_on(tty)
  end

  test "knows the server and the pane that a program is in" do
    with_program("tmux") do |directory, program|
      environment = { "PATH" => directory, "TMUX" => "/tmp/a,b/x,999999999,3", "TMUX_PANE" => "%12" }
      assert_equal [program, ["-S", "/tmp/a,b/x"]], Obentou::Tmux.server(environment).deconstruct
      assert_equal "%12", Obentou::Tmux.pane(environment)
      assert_equal %w[-L default], Obentou::Tmux.default_server(environment).socket_arguments
    end
  end

  data("nothing" => {}, "empty" => { "TMUX" => "", "TMUX_PANE" => "" },
       "nonsense" => { "TMUX" => "yes", "TMUX_PANE" => "%1;x" })
  test "knows when a program is not in tmux" do |environment|
    assert_nil Obentou::Tmux.server(environment)
    assert_nil Obentou::Tmux.pane(environment)
  end

  private

  def with_program(name)
    Dir.mktmpdir do |directory|
      path = File.join(directory, name)
      File.write(path, "#!/bin/sh\n", perm: 0o700)
      yield directory, path
    end
  end
end
