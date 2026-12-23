# frozen_string_literal: true

require "remote_control_helpers"

class RemoteControlTest < Test::Unit::TestCase
  include RemoteControlHelpers

  # -- Requests --------------------------------------------------------------

  test "hands a request over and sends its answer" do
    around do
      start
      client = connect(%({"command":"send-text","arguments":{"text":"弁当"}}\n))
      request = take
      assert_equal ["send-text", { "text" => "弁当" }], [request.command, request.arguments]
      assert_nil @server.take
      assert_false @server.request?
      request.answer("eaten")
      assert_equal({ "ok" => true, "result" => "eaten" }, read_answer(client))
    end
  end

  test "tells that a request waits, and does not wait itself" do
    around do
      start
      assert_false @server.request?
      assert_nil @server.take
      connect(CLEAR)
      @woken.pop
      assert_true @server.request?
    end
  end

  test "answers several requests of a connection in order" do
    around do
      start_answering { |request| request.answer(request.arguments["n"]) }
      lines = Array.new(50) { |n| %({"command":"x","arguments":{"n":#{n}}}\n) }
      client = connect(lines.join)
      assert_equal((0...50).to_a, Array.new(50) { read_answer(client)["result"] })
      client.write(lines[7])
      assert_equal 7, read_answer(client)["result"]
    end
  end

  test "a client has at most one request waiting" do
    around do
      start
      client = connect(CLEAR * 3)
      request = take
      sleep 0.1
      assert_nil @server.take
      request.answer(1)
      take.refuse("no")
      assert_equal [{ "ok" => true, "result" => 1 }, { "ok" => false, "error" => "no" }],
                   [read_answer(client), read_answer(client)]
    end
  end

  test "a large answer arrives as a whole" do
    around do
      text = "弁当\n" * 500_000
      start_answering { |request| request.answer(text) }
      assert_equal text, read_answer(connect(CLEAR))["result"]
    end
  end

  test "a line can arrive in pieces" do
    around do
      start_answering { |request| request.answer(request.command) }
      client = connect
      CLEAR.each_char { |character| client.write(character) }
      assert_equal "clear", read_answer(client)["result"]
    end
  end

  data("not JSON" => "{\n", "not UTF-8" => "{\"command\":\"\xFF\"}\n", "no object" => "[]\n",
       "too deep" => "#{"[" * 100_000}\n", "nothing" => "\n")
  test "answers a line that is no request, and goes on" do |line|
    around do
      start_answering { |request| request.answer("here") }
      client = connect(line, CLEAR)
      answer = read_answer(client)
      assert_equal [false, String], [answer["ok"], answer["error"].class]
      assert_equal "here", read_answer(client)["result"]
    end
  end

  test "a request can be as long as the limit" do
    around do
      start_answering { |request| request.answer(request.arguments["text"].size) }
      frame = %({"command":"x","arguments":{"text":""}})
      size = LIMIT - frame.size
      assert_equal size, read_answer(connect("#{frame.sub('""', "\"#{"a" * size}\"")}\n"))["result"]
    end
  end

  test "a request that is too long ends the connection" do
    around do
      start
      client = connect
      writer = Thread.new do
        client.write("a" * (LIMIT * 3))
      rescue SystemCallError
        nil # It has heard enough.
      end
      answer = read_answer(client)
      assert_equal [false, "a request has at most #{LIMIT} bytes"], answer.values
      assert_ended(client)
      writer.join
    end
  end

  # Only a part of the line has come, although it could be a whole one.
  test "a carriage return does not make a line that is too long shorter" do
    around do
      start
      client = connect("#{CLEAR.chomp.ljust(LIMIT)}\r")
      assert_match(/at most/, read_answer(client)["error"])
      assert_nil @server.take
    end
  end

  # With -U, nc closes its side at the end of its input.
  data("a line" => CLEAR, "a line without its end" => CLEAR.chomp, "two lines" => CLEAR * 2)
  test "a client that closes its side after a request gets its answer" do |lines|
    around do
      start_answering { |request| request.answer(1) }
      client = connect(lines)
      client.close_write
      [lines.count("\n"), 1].max.times { assert_equal 1, read_answer(client)["result"] }
      assert_ended(client)
    end
  end

  test "a client can be gone when its answer comes" do
    around do
      start
      connect(CLEAR).close
      request = take
      assert_nothing_raised { request.answer("a" * 1_000_000) }
      other = connect(CLEAR)
      request = take
      request.answer(2)
      assert_equal 2, read_answer(other)["result"]
      @server.close
      assert_nothing_raised { request.answer(3) }
    end
  end

  test "an answer can come after the end of the server" do
    around do
      start
      connect(CLEAR)
      request = take
      @server.close
      assert_nothing_raised { request.answer(1) }
    end
  end

  # -- Clients that are slow or many -----------------------------------------

  test "drops a client that is silent" do
    around do
      start(silence: 0.2)
      assert_ended(connect)
    end
  end

  test "drops a client that does not finish its line, however busy it is" do
    around do
      start(silence: 10, line_time: 0.3)
      client = connect
      assert_raise(Errno::EPIPE, Errno::ECONNRESET) do
        loop do
          client.write("a")
          sleep 0.02
        end
      end
    end
  end

  test "drops a client that does not read its answer" do
    around do
      start(silence: 0.3)
      client = connect(CLEAR)
      take.answer("a" * 20_000_000)
      sleep 1
      read = client.read
      assert_operator read.bytesize, :<, 20_000_000
    end
  end

  test "a request that waits longer than the limits is still answered" do
    around do
      start(silence: 0.1, line_time: 0.1)
      client = connect(CLEAR)
      request = take
      sleep 0.4
      request.answer(1)
      assert_equal 1, read_answer(client)["result"]
    end
  end

  test "slow clients do not hold up the others" do
    around do
      start
      connect(CLEAR)
      take.answer("a" * 20_000_000)
      connect('{"command"')
      connect
      connect(CLEAR)
      waiting = take
      client = connect(CLEAR)
      take.answer("quick")
      assert_equal "quick", read_answer(client)["result"]
      waiting.answer(1)
    end
  end

  test "clients that are too many hear it at once" do
    around do
      start_answering { |request| request.answer(1) }
      clients = Array.new(16) { connect(CLEAR) }
      clients.each { |client| assert_equal 1, read_answer(client)["result"] }
      extra = connect
      assert_match(/too many/, read_answer(extra)["error"])
      assert_ended(extra)
      clients.pop.close
      wait_until { read_answer(connect(CLEAR))["ok"] }
    end
  end
end
