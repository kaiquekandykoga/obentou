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
      # The id and the number of an image.
      ID_KEYS = %w[i I].freeze
      MAX_ID = (1 << 32) - 1
      PNG = 100
      FORMATS = [24, 32, PNG].freeze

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
      # frame. Some programs add the id of the transfer. Everything else is a new
      # command: this transfer was interrupted.
      #
      # Some programs repeat the whole header in every chunk, and kitty accepts
      # that. But a user who interrupts a program often runs it again, which
      # sends the same header too. Then the data starts again as well.
      def continued_by?(command)
        keys = command.header
        extra = action == "f" && keys["a"] == "f" ? keys.except("a") : keys
        return true if extra.empty? || extra == header.slice(*ID_KEYS)

        keys == header && command.payload != @first_payload
      end

      # Adds the payload of the next chunk. A chunk can have its own padding,
      # or end anywhere, so only text that ends in padding is decoded alone. The
      # last chunk that says how quiet the terminal is counts.
      def <<(chunk)
        decode_payload if @payload.end_with?("=")
        @encoded_size += chunk.payload.bytesize
        @payload << chunk.payload
        @options["q"] = chunk["q"] if chunk.quiet.positive?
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
      def valid_ids? = [id, number, positive("p")].compact.all? { |id| id <= MAX_ID }

      # Checks everything that the keys say before it reads or decompresses.
      def decode_image
        raise Failure.new("EINVAL", "unknown compression") unless [nil, "z"].include?(self["o"])

        format = integer("f") || 32
        raise Failure.new("EINVAL", "unknown format") unless FORMATS.include?(format)

        size = raw_size(format / 8) unless format == PNG
        case self["t"] || "d"
        when "d" then decode(direct_data, size, format)
        when "f", "t" then decode_file(size, format)
        else raise Failure.new("EINVAL", "unsupported transmission medium")
        end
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

      def direct_data
        decode_payload
        @data
      end

      def width = integer("s") || 0
      def height = integer("v") || 0

      def raw_size(channels)
        Graphics.check_size!(width, height)
        width * height * channels
      end

      # Only raw pixels have a +size+ that is known before.
      def decode(data, size, format)
        data = Graphics.inflate(data, limit: size ? size + Png::EXCESS_LIMIT : FILE_LIMIT) if self["o"]
        return Decoder.decode(data) unless size
        raise DecodeError, "not enough pixel data" if data.bytesize < size

        Image.new(width:, height:, channels: format / 8, pixels: data.byteslice(0, size))
      end

      # The program can run on another computer or in a sandbox. It must not
      # learn whether a file exists or what is in it, so there is one answer for
      # all mistakes.
      def decode_file(size, format)
        path = direct_data
        data = read_file(path, self["o"] ? FILE_LIMIT : size || FILE_LIMIT)
        remove_temporary(path) if self["t"] == "t"
        decode(data, size, format)
      rescue DecodeError, SystemCallError, ArgumentError, RangeError
        raise Failure.new("EBADF", "cannot read the file")
      end

      def read_file(path, limit)
        path = File.realpath(path)
        raise DecodeError, "not a regular file" unless self.class.readable_path?(path) && File.file?(path)

        File.binread(path, [positive("S") || limit, limit].min, integer("O") || 0) || ""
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
