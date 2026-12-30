# frozen_string_literal: true

module Obentou
  class Terminal
    # Device control strings: "DCS prefix parameters intermediates final data".
    # They carry sixel images and questions about settings and capabilities.
    module DeviceControl
      # What terminfo says about a terminal, for programs that do not trust the
      # entry of the system. As in xterm, the values have real escape characters.
      # rubocop:disable-next Style/FormatStringToken -- this is the syntax of terminfo.
      CAPABILITIES = {
        "TN" => "xterm-256color", "name" => "xterm-256color", # The value of TERM.
        "Co" => "256", "colors" => "256", "RGB" => "8/8/8",
        "Tc" => nil, "Su" => nil, # These have no value.
        "Smulx" => "\e[4:%p1%dm",
        "Setulc" => "\e[58:2::%p1%{65536}%/%d:%p1%{256}%/%{255}%&%d:%p1%{255}%&%dm",
        "Ss" => "\e[%p1%d q", "Se" => "\e[0 q", "Ms" => "\e]52;%p1%s;%p2%s\a",
        "setrgbf" => "\e[38:2:%p1%d:%p2%d:%p3%dm", "setrgbb" => "\e[48:2:%p1%d:%p2%d:%p3%dm"
      }.freeze
      # Names in one question, and the bytes of a name.
      NAME_LIMIT = 64
      HEX_NAME = /\A(?:\h\h){1,64}\z/

      def dcs(prefix, params, intermediates, final, data)
        case prefix + intermediates + final
        when "q" then draw_sixel(params, data)
        when "$q" then report_setting(data)
        when "+q" then report_capabilities(data)
        end
      end

      private

      def report_setting(name)
        value = case name
                when "m" then Sgr.describe(@style)
                when "r" then "#{@screen.top + 1};#{@screen.bottom + 1}"
                when "s" then "#{@screen.left + 1};#{@screen.right + 1}"
                when " q" then cursor_style_code
                when "\"q" then @style.protected? ? 1 : 0
                end
        reply(value ? "\eP1$r#{value}#{name}\e\\" : "\eP0$r\e\\")
      end

      # The parameter of #select_cursor. Odd ones blink.
      def cursor_style_code = (Csi::CURSOR_SHAPES.index(@cursor_shape) * 2) + (cursor_blink? ? 1 : 2)

      def report_capabilities(data)
        names = data.split(";", NAME_LIMIT + 1).first(NAME_LIMIT)
        names << "" if names.empty?
        names.each { |name| report_capability(name) }
      end

      # A name comes back only when it cannot be anything else.
      def report_capability(hex)
        return reply("\eP0+r\e\\") unless hex.match?(HEX_NAME)

        name = [hex].pack("H*").force_encoding(Encoding::UTF_8)
        return reply("\eP0+r#{hex}\e\\") unless CAPABILITIES.key?(name)

        value = CAPABILITIES[name]
        reply("\eP1+r#{hex}#{"=#{value.unpack1("H*")}" if value}\e\\")
      end
    end
  end
end
