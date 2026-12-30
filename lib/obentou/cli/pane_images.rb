# frozen_string_literal: true

module Obentou
  class Cli
    # Shows images in a pane of tmux. The image goes through tmux to the terminal,
    # and the pane gets text that stands for it, which tmux moves like any other.
    class PaneImages
      # How many base64 characters one command of the kitty protocol can have.
      CHUNK_SIZE = 4096
      # The text has numbers for so many rows and columns.
      CELL_LIMIT = Graphics::Placeholder::DIACRITICS.size
      # In pixels, for a tmux that does not know it.
      USUAL_CELL = [10, 20].freeze
      IDS = (256..0xFFFFFF)
      FORMAT = "\#{allow-passthrough},\#{pane_width},\#{client_cell_width},\#{client_cell_height}"

      def initialize(server, pane, output)
        @output = output
        target = pane ? ["-t", pane] : []
        passthrough, width, *cell = server&.run("display-message", "-p", *target, FORMAT).to_s.strip.split(",", -1)
        raise Error, "tmux does not answer" unless width.to_i.positive?

        check(passthrough)
        @width = [width.to_i, CELL_LIMIT].min
        @cell = cell.map(&:to_i)
        @cell = USUAL_CELL unless @cell.size == 2 && @cell.all?(&:positive?)
      end

      # Raises DecodeError when the picture cannot be read.
      def show(data)
        png, width, height = to_png(data)
        cols, rows = cells(width, height)
        id = rand(IDS)
        send_image(png, "a=T,U=1,q=2,f=100,i=#{id},c=#{cols},r=#{rows}")
        @output.puts Graphics::Placeholder.rows(id:, cols:, rows:)
      end

      private

      # A tmux without the setting lets everything through.
      def check(passthrough)
        return unless %w[off 0].include?(passthrough)

        raise Error, "tmux keeps images back: ~/.tmux.conf needs the line " \
                     "`#{Tmux::Configuration::SETTINGS["allow-passthrough"]}`"
      end

      def to_png(data)
        if data.start_with?(Graphics::Png::SIGNATURE)
          size = data.unpack("x16NN") if data.bytesize >= Graphics::Png::FIRST_CHUNK_END
          raise Graphics::DecodeError, "damaged PNG file" unless size&.all?(&:positive?)

          return [data, *size]
        end
        image = decode(data)
        [Graphics::Png.encode(image.width, image.height, image.pixels, channels: image.channels),
         image.width, image.height]
      end

      def decode(data)
        Graphics::Decoder.fallback ||= Native::SdlImage.method(:decode) if Native::SdlImage.load
        Graphics::Decoder.decode(data)
      end

      # Small images keep their size, and all of them their shape.
      def cells(width, height)
        cols, rows = [width, height].zip(@cell).map { |pixels, size| Rational(pixels, size) }
        scale = [1, @width / cols, CELL_LIMIT / rows].min
        [cols, rows].map { |count| (count * scale).ceil }
      end

      def send_image(png, keys)
        chunks = [png].pack("m0").scan(/.{1,#{CHUNK_SIZE}}/o)
        chunks.each_with_index do |chunk, index|
          keys = "q=2" if index.positive?
          pass_through("\e_G#{keys},m=#{index == chunks.size - 1 ? 0 : 1};#{chunk}\e\\")
        end
      end

      def pass_through(sequence) = @output.print("\ePtmux;#{sequence.gsub("\e", "\e\e")}\e\\")
    end
  end
end
