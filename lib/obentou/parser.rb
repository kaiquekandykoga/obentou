# frozen_string_literal: true

require "strscan"

module Obentou
  # Splits a stream of terminal output into text, controls and sequences, and
  # calls the matching method of the handler. Input can be cut anywhere, even
  # in the middle of a character.
  class Parser
    TEXT = /[^\x00-\x1F\x7F-\u009F]+/
    COMPLETE_CSI = %r{\e\[([<=>?]?)([\d:;]*)([ -/]*)([@-~])}
    CSI_PARAMETERS = /[ -?]+/
    CSI_BODY = %r{\A([<=>?]?)([\d:;]*)([ -/]*)\z}
    STRING_BODY = /[^\a\x18\x1A\e\u009C]+/
    DCS_BODY = %r{\A([<=>?]?)([\d:;]*)([ -/]*)([@-~])}
    STRING_KINDS = { "]" => :osc, "P" => :dcs, "_" => :apc, "^" => :ignored, "X" => :ignored }.freeze
    STRING_LIMIT = 64 * 1024 * 1024

    ESCAPE = "\e"
    CANCEL = /\A[\x18\x1A]/
    private_constant :ESCAPE, :CANCEL

    def initialize(handler, string_limit: STRING_LIMIT)
      @handler = handler
      @string_limit = string_limit
      @tail = String.new(encoding: Encoding::BINARY)
      @buffer = +""
      @state = :ground
    end

    def feed(bytes)
      scanner = StringScanner.new(decode(bytes))
      send(@state, scanner) until scanner.eos?
    end

    private

    # Returns valid UTF-8 and keeps an incomplete last character for later.
    def decode(bytes)
      text = @tail << bytes
      keep = incomplete_bytes(text)
      @tail = text.byteslice(text.bytesize - keep, keep)
      text = text.byteslice(0, text.bytesize - keep).force_encoding(Encoding::UTF_8)
      text.valid_encoding? ? text : text.scrub("\uFFFD")
    end

    def incomplete_bytes(text)
      1.upto([3, text.bytesize].min) do |count|
        byte = text.getbyte(-count)
        return 0 if byte < 0x80
        next if byte < 0xC0

        length = if byte >= 0xF0 then 4
                 else
                   byte >= 0xE0 ? 3 : 2
                 end
        return length > count ? count : 0
      end
      0
    end

    def ground(scanner)
      if (text = scanner.scan(TEXT))
        @handler.print(text)
      elsif scanner.skip(COMPLETE_CSI)
        @handler.csi(scanner[1], scanner[2], scanner[3], scanner[4])
      else
        char = scanner.getch
        char == ESCAPE ? enter(:escape) : execute(char)
      end
    end

    def escape(scanner)
      char = scanner.getch
      case char
      when "[" then @buffer.empty? ? enter(:control_sequence) : finish_escape(char)
      when "]", "P", "_", "^", "X" then @buffer.empty? ? enter_string(char) : finish_escape(char)
      when " ".."/" then @buffer << char
      when "0".."~" then finish_escape(char)
      else interrupt(char)
      end
    end

    def finish_escape(final)
      intermediates = @buffer
      enter(:ground)
      @handler.esc(intermediates, final)
    end

    def control_sequence(scanner)
      if (parameters = scanner.scan(CSI_PARAMETERS))
        @buffer << parameters
        enter(:ground) if @buffer.bytesize > @string_limit
        return
      end

      char = scanner.getch
      return interrupt(char) unless char.between?("@", "~")

      body = CSI_BODY.match(@buffer)
      enter(:ground)
      @handler.csi(body[1], body[2], body[3], char) if body
    end

    def string(scanner)
      if (body = scanner.scan(STRING_BODY))
        @overflow ||= @buffer.bytesize + body.bytesize > @string_limit
        @buffer << body unless @overflow || @kind == :ignored
        return
      end

      case char = scanner.getch
      when ESCAPE then @state = :string_end
      when "\u009C" then finish_string
      when "\a" then @kind == :osc ? finish_string : nil
      else interrupt(char)
      end
    end

    def string_end(scanner)
      # Any other character starts a new sequence and abandons the string.
      scanner.skip(/\\/) ? finish_string : enter(:escape)
    end

    def finish_string
      kind = @kind
      body = @buffer
      overflow = @overflow
      enter(:ground)
      return if overflow || kind == :ignored
      return @handler.public_send(kind, body) unless kind == :dcs

      header = DCS_BODY.match(body)
      @handler.dcs(*header.captures, header.post_match) if header
    end

    # A control character inside a sequence is executed; some of them, and the
    # start of another sequence, also end it.
    def interrupt(char)
      if char == ESCAPE then enter(:escape)
      elsif char.match?(CANCEL) then enter(:ground)
      else execute(char)
      end
    end

    def execute(char)
      code = char.ord
      @handler.execute(code) if code < 0x20
    end

    def enter(state)
      @state = state
      @buffer = +""
    end

    def enter_string(introducer)
      enter(:string)
      @kind = STRING_KINDS.fetch(introducer)
      @overflow = false
    end
  end
end
