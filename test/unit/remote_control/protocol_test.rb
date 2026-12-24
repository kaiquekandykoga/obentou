# frozen_string_literal: true

require "test_helper"

class RemoteControlProtocolTest < Test::Unit::TestCase
  Protocol = Obentou::RemoteControl::Protocol

  test "reads a request" do
    line = %({"command":"send-text","arguments":{"text":"弁当\\n"}}).b
    assert_equal ["send-text", { "text" => "弁当\n" }], Protocol.read_request(line)
    assert_equal ["clear", {}], Protocol.read_request(%({"command":"clear"}\r))
  end

  data(
    "no JSON" => ["{", /not valid JSON/], "nothing" => ["", /not valid JSON/],
    "not UTF-8" => ["{\"command\":\"\xE9\"}", /not valid UTF-8/], "a list" => ["[1]", /JSON object/],
    "null" => ["null", /JSON object/], "no number at all" => ['{"command":NaN}', /not valid JSON/],
    "nested too deeply" => ["#{"[" * 5000}#{"]" * 5000}", /nested too deeply/],
    "deep arguments" => [%({"command":"clear","arguments":{"a":#{"[" * 50}#{"]" * 50}}}), /nested too deeply/],
    "no command" => ["{}", /"command"/], "a command that is no text" => ['{"command":1}', /"command"/],
    "arguments that are no object" => ['{"command":"clear","arguments":[]}', /"arguments"/],
    "arguments that are null" => ['{"command":"clear","arguments":null}', /"arguments"/],
    "an unknown member" => ['{"command":"get-text","args":{}}', /"args"/]
  )
  test "explains a mistake in a request" do |(line, message)|
    error = assert_raise(Obentou::Error) { Protocol.read_request(line.b) }
    assert_match message, error.message
  end

  test "writes one line" do
    assert_equal %({"ok":true,"result":"a\\nb"}\n), Protocol.write({ ok: true, result: "a\nb" })
  end

  test "writes valid JSON whatever the text is" do
    texts = ["caf\xE9", "caf\xE9".b, "弁当".b, "弁当".encode("EUC-JP"), "弁\xFF".dup.force_encoding("EUC-JP")]
    line = Protocol.write({ result: texts, error: { cwd: "\xFF" } })
    assert_true line.valid_encoding?
    assert_equal({ "result" => ["caf\uFFFD", "caf\uFFFD", "弁当", "弁当"], "error" => { "cwd" => "\uFFFD" } },
                 JSON.parse(line).tap { |read| read["result"].pop })
  end
end
