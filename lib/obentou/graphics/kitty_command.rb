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
      # Normal files that are only in memory. Not every system has it.
      SHARED_MEMORY = "/dev/shm"
      # Keys that can be different in every chunk of a transfer.
      CHUNK_KEYS = %w[m q].freeze

      # The Base64 text that is not decoded yet, and the size of all of it.
      attr_reader :payload, :encoded_size

      def self.parse(body)
        control, payload = body.delete_prefix("G").split(";", 2)
        options = control.to_s.split(",").filter_map { |pair| pair.split("=", 2) if pair.include?("=") }.to_h
        new(options, payload.to_s)
      end

      # Both get the real path of a file, without symbolic links.
      def self.readable_path?(path)
        path.start_with?("#{SHARED_MEMORY}/") || FORBIDDEN_DIRECTORIES.none? { |directory| path.start_with?(directory) }
      end

      # Any program can ask for this, so only delete what the protocol allows.
      def self.deletable_path?(path)
        path.include?(TEMPORARY_MARK) && [Dir.tmpdir, "/tmp", SHARED_MEMORY].any? do |directory|
          directory = File.realpath(directory) if File.directory?(directory)
          path.b.start_with?("#{directory}/".b)
        end
      end

      def initialize(options, payload)
        @options = options
        @payload = payload.b
        @first_payload = @payload.dup
        @data = "".b
        @encoded_size = payload.bytesize
      end

      # Whether +command+ is the next chunk of this transfer. By the protocol it
      # has only the keys of a chunk, and the action when it is an animation
      # frame. Everything else is a new command: this transfer was interrupted.
      #
      # Some programs repeat the whole header in every chunk, and kitty accepts
      # that. But a user who interrupts a program often runs it again, which
      # sends the same header too. Then the data starts again as well.
      def continued_by?(command)
        keys = command.header
        return true if keys.empty? || (action == "f" && keys == { "a" => "f" })

        keys == header && command.payload != @first_payload
      end

      # Adds the payload of the next chunk. A chunk can have its own padding,
      # or end anywhere, so only text that ends in padding is decoded alone.
      def <<(chunk)
        decode_payload if @payload.end_with?("=")
        @encoded_size += chunk.bytesize
        @payload << chunk
        self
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

      protected

      def header = @options.except(*CHUNK_KEYS)

      private

      def decode_payload
        @data << @payload.unpack1("m")
        @payload.clear
      end

      def raw_image(data, channels)
        width = integer("s") || 0
        height = integer("v") || 0
        Graphics.check_size!(width, height)
        size = width * height * channels
        raise Failure.new("EINVAL", "not enough pixel data") if data.bytesize < size

        Image.new(width:, height:, channels:, pixels: data.byteslice(0, size))
      end

      def load_data
        decode_payload
        case self["t"] || "d"
        when "d" then @data
        when "f" then read_file(@data)
        when "t" then read_file(@data).tap { remove_temporary(@data) }
        else raise Failure.new("EINVAL", "unsupported transmission medium")
        end
      end

      def read_file(path)
        path = File.realpath(path)
        raise Failure.new("EBADF", "not a regular file") unless self.class.readable_path?(path) && File.file?(path)

        File.binread(path, [positive("S") || FILE_LIMIT, FILE_LIMIT].min, integer("O") || 0) || ""
      rescue SystemCallError, ArgumentError, RangeError
        raise Failure.new("EBADF", "cannot read the file")
      end

      def remove_temporary(path)
        path = File.realpath(path)
        File.delete(path) if self.class.deletable_path?(path)
      rescue SystemCallError
        nil # The file is gone, or it is not ours to delete.
      end
    end
  end
end
