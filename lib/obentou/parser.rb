# frozen_string_literal: true

require "strscan"

module Obentou
  # Splits a stream of terminal output into text, controls and sequences, and
  # calls the matching method of the handler. Input can be cut anywhere, even
  # in the middle of a character.
  class Parser
    TEXT = /[^\x00-\x1F\x7F-\u009F]+/
    # Bytes of parameters and intermediates. Longer sequences are ignored.
    SEQUENCE_LIMIT = 4096
    # Bounded, because matching a long run takes about 50 times its memory.
    COMPLETE_CSI = %r{\e\[([<=>?]?)([\d:;]{0,#{SEQUENCE_LIMIT}})([ -/]{0,#{SEQUENCE_LIMIT}})([@-~])}
    CSI_PARAMETERS = /[ -?]{1,#{SEQUENCE_LIMIT}}/
    CSI_BODY = %r{\A([<=>?]?)([\d:;]*)([ -/]*)\z}
    STRING_BODY = /[^\a\x18\x1A\e\u009C]+/
    DCS_BODY = %r{\A([<=>?]?)([\d:;]*)([ -/]*)([@-~])}
    STRING_KINDS = { "]" => :osc, "P" => :dcs, "_" => :apc, "^" => :ignored, "X" => :ignored }.freeze
    STRING_LIMIT = 64 * 1024 * 1024

    # The start of a character at the end of the input. Bytes that no character
    # contains in this place are invalid, whatever follows.
    INCOMPLETE = /
      (?: [\xC2-\xDF]
        | \xE0 [\xA0-\xBF]? | \xED [\x80-\x9F]? | [\xE1-\xEC\xEE\xEF] [\x80-\xBF]?
        | \xF0 (?: [\x90-\xBF] [\x80-\xBF]? )? | \xF4 (?: [\x80-\x8F] [\x80-\xBF]? )?
        | [\xF1-\xF3] [\x80-\xBF]{0,2}
      )\z
    /nx
    INCOMPLETE_LIMIT = 3 # Bytes.

    CSI_FRAME = "\e[m".bytesize
    ESCAPE = "\e"
    BELL = "\a"
    STRING_TERMINATOR = "\e\\"
    # Each is short for ESC and the character 0x40 below it.
    C1_CONTROLS = (0x80..0x9F)
    C1_OFFSET = 0x40
    CANCEL = /\A[\x18\x1A]/
    SUBSTITUTE = "\x1A"
    private_constant :CSI_FRAME, :ESCAPE, :BELL, :STRING_TERMINATOR, :C1_CONTROLS, :C1_OFFSET, :CANCEL,
                     :SUBSTITUTE, :INCOMPLETE, :INCOMPLETE_LIMIT

    # How the last string ended: BEL or ST. A reply to it ends in the same way.
    attr_reader :terminator

    def initialize(handler, string_limit: STRING_LIMIT)
      @handler = handler
      @string_limit = string_limit
      @tail = String.new(encoding: Encoding::BINARY)
      @buffer = +""
      @state = :ground
      @overflow = false
      @terminator = BELL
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
      last = text.byteslice([text.bytesize - INCOMPLETE_LIMIT, 0].max, INCOMPLETE_LIMIT).b
      last[INCOMPLETE].to_s.bytesize
    end

    def ground(scanner)
      if (text = scanner.scan(TEXT))
        @handler.print(text)
      elsif (size = scanner.skip(COMPLETE_CSI))
        return if size - CSI_FRAME > SEQUENCE_LIMIT

        @handler.csi(scanner[1], scanner[2], scanner[3], scanner[4])
      else
        char = scanner.getch
        char == ESCAPE ? enter(:escape) : execute(char)
      end
    end

    def escape(scanner) = continue_escape(scanner.getch)

    def continue_escape(char)
      case char
      when "[" then @buffer.empty? ? enter(:control_sequence) : finish_escape(char)
      when "]", "P", "_", "^", "X" then @buffer.empty? ? enter_string(char) : finish_escape(char)
      when " ".."/" then append(char, SEQUENCE_LIMIT)
      when "0".."~" then finish_escape(char)
      else interrupt(char)
      end
    end

    def finish_escape(final)
      intermediates = @buffer
      overflow = @overflow
      enter(:ground)
      @handler.esc(intermediates, final) unless overflow
    end

    def control_sequence(scanner)
      if (parameters = scanner.scan(CSI_PARAMETERS))
        return append(parameters, SEQUENCE_LIMIT)
      end

      char = scanner.getch
      return interrupt(char) unless char.between?("@", "~")

      body = CSI_BODY.match(@buffer) unless @overflow
      enter(:ground)
      @handler.csi(body[1], body[2], body[3], char) if body
    end

    def string(scanner)
      if (body = scanner.scan(STRING_BODY))
        append(body, @string_limit) unless @kind == :ignored
        return
      end

      case char = scanner.getch
      when ESCAPE then @state = :string_end
      when "\u009C" then finish_string(STRING_TERMINATOR)
      when BELL then @kind == :osc ? finish_string(BELL) : nil
      else interrupt(char)
      end
    end

    def string_end(scanner)
      # Any other character starts a new sequence and abandons the string.
      scanner.skip(/\\/) ? finish_string(STRING_TERMINATOR) : enter(:escape)
    end

    def finish_string(terminator)
      @terminator = terminator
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
    # start of another sequence, also end it. So does, like in xterm, a
    # character above ASCII, which is lost. A substitute character is shown.
    def interrupt(char)
      if char == ESCAPE then enter(:escape)
      elsif char.match?(CANCEL) || char.ord > C1_CONTROLS.end
        enter(:ground)
        execute(char) if char == SUBSTITUTE
      else execute(char)
      end
    end

    def execute(char)
      code = char.ord
      if code < 0x20 then @handler.execute(code)
      elsif C1_CONTROLS.cover?(code)
        enter(:escape)
        continue_escape((code - C1_OFFSET).chr)
      end
    end

    def enter(state)
      @state = state
      @buffer = +""
      @overflow = false
    end

    # A sequence that is too long is read up to its end, and then ignored.
    def append(text, limit)
      @overflow ||= @buffer.bytesize + text.bytesize > limit
      @buffer << text unless @overflow
    end

    def enter_string(introducer)
      enter(:string)
      @kind = STRING_KINDS.fetch(introducer)
    end
  end
end
