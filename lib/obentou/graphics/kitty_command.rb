# frozen_string_literal: true

require "tmpdir"

module Obentou
  module Graphics
    # One command of the kitty graphics protocol: "Gkey=value,...;payload".
    # https://sw.kovidgoyal.net/kitty/graphics-protocol/
    class KittyCommand
      class Failure < Error
        attr_reader :code

        def initialize(code, message)
          @code = code
          super(message)
        end
      end

      FILE_LIMIT = 256 * 1024 * 1024
      TEMPORARY_MARK = "tty-graphics-protocol"
      FORBIDDEN_DIRECTORIES = %w[/dev/ /proc/ /sys/].freeze

      attr_reader :payload

      def self.parse(body)
        control, payload = body.delete_prefix("G").split(";", 2)
        options = control.to_s.split(",").filter_map { |pair| pair.split("=", 2) if pair.include?("=") }.to_h
        new(options, payload.to_s)
      end

      def initialize(options, payload)
        @options = options
        @payload = payload
      end

      def [](key) = @options[key]
      def integer(key) = @options[key]&.to_i

      # Zero means "not given" for ids and sizes.
      def positive(key)
        value = integer(key)
        value if value&.positive?
      end

      def action = @options.fetch("a", "t")
      def last_chunk? = integer("m") != 1
      def quiet = integer("q") || 0
      def id = positive("i")
      def number = positive("I")

      # A new command with the options of this one and all the chunks.
      def with_payload(payload) = self.class.new(@options, payload)

      def decode_image
        data = load_data
        data = Graphics.inflate(data, limit: FILE_LIMIT) if self["o"] == "z"
        format = integer("f") || 32
        return Decoder.decode(data) if format == 100
        raise Failure.new("EINVAL", "unknown format") unless [24, 32].include?(format)

        raw_image(data, format / 8)
      rescue DecodeError => e
        raise Failure.new("EINVAL", e.message)
      end

      private

      def raw_image(data, channels)
        width = integer("s") || 0
        height = integer("v") || 0
        Graphics.check_size!(width, height)
        size = width * height * channels
        raise Failure.new("EINVAL", "not enough pixel data") if data.bytesize < size

        Image.new(width:, height:, channels:, pixels: data.byteslice(0, size))
      end

      def load_data
        data = payload.unpack1("m")
        case self["t"] || "d"
        when "d" then data
        when "f" then read_file(data)
        when "t" then read_file(data).tap { remove_temporary(data) }
        else raise Failure.new("EINVAL", "unsupported transmission medium")
        end
      end

      def read_file(path)
        path = File.realpath(path)
        if FORBIDDEN_DIRECTORIES.any? { |directory| path.start_with?(directory) } || !File.file?(path)
          raise Failure.new("EBADF", "not a regular file")
        end

        File.binread(path, [positive("S") || FILE_LIMIT, FILE_LIMIT].min, integer("O") || 0) || ""
      rescue SystemCallError, ArgumentError, RangeError
        raise Failure.new("EBADF", "cannot read the file")
      end

      # Any program can ask for this, so only delete what the protocol allows.
      def remove_temporary(path)
        path = File.realpath(path)
        directories = [Dir.tmpdir, "/tmp"].select { |directory| File.directory?(directory) }
        temporary = directories.any? { |directory| path.start_with?("#{File.realpath(directory)}/") }
        File.delete(path) if temporary && File.basename(path).include?(TEMPORARY_MARK)
      rescue SystemCallError
        nil # The file is gone, or it is not ours to delete.
      end
    end
  end
end
