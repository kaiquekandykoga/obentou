# frozen_string_literal: true

require "uri"

module Obentou
  class Terminal
    # Operating system commands: "OSC code ; text".
    module Osc
      # Code => method that receives the text.
      COMMANDS = {
        "0" => :change_title, "2" => :change_title, "4" => :palette_colors, "7" => :change_cwd, "8" => :change_link,
        "9" => :notify_or_progress, "52" => :write_clipboard, "99" => :notify_in_parts, "104" => :reset_palette,
        "133" => :mark_command, "777" => :notify_with_title, "1337" => :iterm_command, "8133" => :mark_pane_command
      }.freeze
      DYNAMIC_COLORS = { 10 => :foreground, 11 => :background, 12 => :cursor, 17 => :selection }.freeze
      LAST_DYNAMIC_COLOR = DYNAMIC_COLORS.keys.max
      # Entries in one command: as many as there are colors.
      COLOR_LIMIT = 256
      # The targets of xterm that mean the clipboard here: the clipboard itself,
      # and the selection, which is what the user has configured in xterm. There
      # is no primary selection, so what is only for that one, or for the
      # secondary selection and the cut buffers, must not replace the clipboard.
      CLIPBOARD_TARGETS = /[cs]/
      CLIPBOARD_LIMIT = 8 * 1024 * 1024
      # Characters. The title stack keeps several of them.
      TITLE_LIMIT = 1024
      # Bytes, as in VTE. The address stays in memory as long as its cells.
      LINK_LIMIT = 2083
      # Bytes of a path. Systems allow at most 4096 in a call.
      PATH_LIMIT = 4096
      # Bytes of the name of a computer, as in DNS.
      HOST_LIMIT = 255

      def osc(body)
        @tail = @last_char = nil
        code, text = body.split(";", 2)
        text ||= ""
        code = code&.sub(/\A0+(?=\d)/, "")
        case code
        when "10", "11", "12", "17" then dynamic_colors(code.to_i, text)
        when "110", "111", "112", "117" then @palette.reset(DYNAMIC_COLORS.fetch(code.to_i - 100))
        else (name = COMMANDS[code]) && send(name, text)
        end
      end

      private

      def change_title(text)
        text = text[0, TITLE_LIMIT].gsub(/\p{Cc}+/, " ")
        return if text == @title

        @title = text
        emit(:title, text)
      end

      def palette_colors(text)
        entries(text, COLOR_LIMIT * 2).each_slice(2) do |index, spec|
          next unless spec && (index = color_index(index))

          if spec == "?" then reply("\e]4;#{index};#{Color.to_x11(@palette[index])}#{terminator}")
          elsif (color = Color.try_parse(spec)) then @palette[index] = color
          end
        end
      end

      def reset_palette(text)
        return @palette.reset_indexed if text.empty?

        entries(text, COLOR_LIMIT).filter_map { |index| color_index(index) }.each { |index| @palette.reset(index) }
      end

      # Leaves the rest of a longer list in one piece, since it can be endless.
      def entries(text, limit) = text.split(";", limit + 1).first(limit)

      # nil when +text+ is not the number of a color.
      def color_index(text)
        index = text.to_i if text.match?(/\A\d{1,3}\z/)
        index if index&.between?(0, 255)
      end

      # One command can carry the values of consecutive codes.
      def dynamic_colors(code, text)
        entries(text, LAST_DYNAMIC_COLOR - code + 1).each.with_index(code) do |spec, current|
          name = DYNAMIC_COLORS[current] or next
          if spec == "?" then reply("\e]#{current};#{Color.to_x11(@palette.public_send(name))}#{terminator}")
          elsif (color = Color.try_parse(spec)) then @palette.public_send(:"#{name}=", color)
          end
        end
      end

      # Scripts use the path. A name can have any bytes, but those that are no
      # text, or that a script could pass on to a shell or a terminal, are rare
      # in honest ones and make trouble. The path of another computer, which a
      # shell over ssh sends, means nothing here.
      def change_cwd(text)
        host, path = text.match(%r{\Afile://([^/]*)(/.*)\z}m)&.captures
        return unless path

        path = decode_uri(path)
        return if path.nil? || path.bytesize > PATH_LIMIT || path.match?(/\p{Cc}/) || !local?(host)

        @cwd = path
        emit(:cwd, @cwd)
      end

      def local?(host)
        return true if @local_host.nil? || host.empty? || host.downcase(:ascii) == "localhost"

        host.bytesize <= HOST_LIMIT && @local_host.call(host)
      end

      # nil when the text is malformed.
      def decode_uri(text)
        text = URI.decode_uri_component(text)
        text if text.valid_encoding?
      rescue ArgumentError
        nil
      end

      def change_link(text)
        uri = text.split(";", 2)[1].to_s
        # Interning copies the address, which would keep the whole sequence alive.
        @style = @style.with(link: uri.empty? || uri.bytesize > LINK_LIMIT ? nil : -uri)
        @style = Style::DEFAULT if @style == Style::DEFAULT
      end

      # Programs may write the clipboard. A request to read it is ignored,
      # because any text shown on the screen could make that request. As in xterm,
      # nothing happens without data, while empty data empties the clipboard.
      def write_clipboard(text)
        targets, data = text.split(";", 2)
        return unless data && (targets.empty? || targets.match?(CLIPBOARD_TARGETS))
        return if data == "?" || data.bytesize > CLIPBOARD_LIMIT

        emit(:clipboard, decode_base64(data).force_encoding(Encoding::UTF_8).scrub)
      rescue ArgumentError
        nil # Not valid Base64.
      end

      # Programs break the lines of long text, and some leave out the padding.
      def decode_base64(data)
        data = data.delete("\r\n")
        "#{data}#{"=" * (-data.size % 4)}".unpack1("m0")
      end
    end
  end
end
