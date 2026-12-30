# frozen_string_literal: true

module Obentou
  # The file that lets a window open as the last one was closed. It has the text of
  # the screen, which can be private: only the user can read it. Nothing that is
  # wrong with it raises an error, as the terminal has to open and close anyway.
  class SavedState
    VERSION = 1
    # Bytes of the history and of the screen. Usual rows need less, but text with a
    # color of its own for every character would keep the window from opening for long.
    TEXT_LIMIT = 1024 * 1024
    # JSON needs six bytes for an escape character, and there are two texts.
    SIZE_LIMIT = 13 * TEXT_LIMIT
    # Characters of the name of a tmux session, and bytes of the socket of its server.
    SESSION_LIMIT = 200
    SOCKET_LIMIT = 1024

    # The part of the configuration that decides about the size of the window.
    Settings = Data.define(:font_size, :columns, :rows) do
      def self.of(config)
        new(font_size: SavedState.plain(config.font_size), columns: config.columns, rows: config.rows)
      end
    end

    # What a window looked like, and the +settings+ that it had been opened with.
    # The +history+ and the +screen+ are those of Terminal#contents, and any other
    # part is nil when it is not known. +tmux+ is what was Attached.
    State = Data.define(:geometry, :font_size, :settings, :directory, :history, :screen, :tmux) do
      def initialize(tmux: nil, **) = super
    end

    # The session of tmux that the window showed. +socket+ has the arguments that lead
    # to its server, such as ["-L", "default"].
    Attached = Data.define(:socket, :session)

    class << self
      # Nil when nobody knows the home of the user.
      def default_path
        directory = ENV.fetch("XDG_STATE_HOME", "")
        # The specification says to ignore anything else.
        directory = File.join(Dir.home, ".local", "state") unless directory.start_with?("/")
        File.join(directory, "obentou", "session.json") if directory.start_with?("/")
      rescue ArgumentError
        nil
      end

      # JSON has no fractions such as 27/2.
      def plain(number) = number.is_a?(Integer) ? number : number.to_f
    end

    def initialize(path = self.class.default_path)
      @path = path
    end

    # Returns the state, or nil, and removes the file. So a second window does not
    # show the same text, and text that ends the program does so only once. When two
    # windows open at the same time, only one of them can remove it.
    def take
      return unless @path && File.file?(@path) # Anything else could block.

      text = File.read(@path, encoding: Encoding::UTF_8) if File.size(@path) <= SIZE_LIMIT
      File.unlink(@path)
      text && parse(text)
    rescue StandardError
      nil
    end

    def write(state)
      raise Error, "the home directory is unknown" unless @path

      text = generate(state)
      prepare_directory
      write_privately(text)
    rescue StandardError => e
      report("cannot save what the window shows: #{e.message.scrub}")
    end

    def delete
      File.unlink(@path) if @path && File.file?(@path)
    rescue Errno::ENOENT
      nil # Another window was quicker.
    rescue SystemCallError => e
      report("cannot delete what a window showed: #{e.message.scrub}")
    end

    private

    # -- Writing -----------------------------------------------------------

    def generate(state)
      require "json"
      JSON.generate({ version: VERSION, geometry: state.geometry&.to_h,
                      font_size: state.font_size && self.class.plain(state.font_size),
                      settings: state.settings&.to_h, directory: directory_text(state.directory),
                      history: newest(state.history), screen: newest(state.screen),
                      tmux: state.tmux&.to_h })
    end

    # Names of files can have any bytes, but JSON cannot.
    def directory_text(directory)
      text = directory.to_s.dup.force_encoding(Encoding::UTF_8)
      text if text.valid_encoding? && !text.empty?
    end

    # The end of a text that is too long. Every line has its own colors.
    def newest(text)
      return text if text.bytesize <= TEXT_LIMIT

      text.byteslice(-TEXT_LIMIT, TEXT_LIMIT).scrub("").partition("\r\n").last
    end

    def prepare_directory
      require "fileutils"
      directory = File.dirname(@path)
      FileUtils.mkdir_p(directory, mode: 0o700)
      File.chmod(0o700, directory)
    end

    # The file is private from its first moment, and is complete when it gets its name.
    def write_privately(text)
      temporary = "#{@path}.#{Process.pid}-#{Random.new_seed.to_s(36)[0, 12]}"
      File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        created = true
        file.write(text)
        file.close # The disk can be full.
        publish(temporary)
        created = false
      ensure
        File.unlink(temporary) if created
      end
    end

    def publish(temporary) = File.rename(temporary, @path)

    def report(message)
      warn "obentou: #{message}"
    rescue SystemCallError, IOError
      nil # Nobody reads it.
    end

    # -- Reading -----------------------------------------------------------

    def parse(text)
      require "json"
      document = JSON.parse(text)
      return unless document.is_a?(Hash) && document["version"] == VERSION

      State.new(geometry: geometry(document["geometry"]), font_size: font_size(document["font_size"]),
                settings: settings(document["settings"]), directory: directory(document["directory"]),
                history: string(document["history"]) || "", screen: string(document["screen"]) || "",
                tmux: attached(document["tmux"]))
    end

    def geometry(value)
      return unless value.is_a?(Hash)

      numbers = value.values_at("x", "y", "width", "height")
      fullscreen = value["fullscreen"]
      return unless numbers.all?(Integer) && [true, false].include?(fullscreen)

      Window::Geometry.new(*numbers, fullscreen)
    end

    def settings(value)
      return unless value.is_a?(Hash)

      size = font_size(value["font_size"])
      columns, rows = value.values_at("columns", "rows")
      Settings.new(font_size: size, columns:, rows:) if size && [columns, rows].all?(Integer)
    end

    # Its parts end up in the line of a shell.
    def attached(value)
      return unless value.is_a?(Hash)

      session = line(value["session"])
      socket = value["socket"]
      return unless session && session.length <= SESSION_LIMIT && socket.is_a?(Array) && socket.size == 2

      option, place = socket.map { |word| line(word) }
      return unless place && place.bytesize <= SOCKET_LIMIT
      return unless option == "-L" || (option == "-S" && place.start_with?("/"))

      Attached.new(socket: [option, place], session:)
    end

    def line(value) = string(value)&.then { |text| text unless text.empty? || text.match?(/[[:cntrl:]]/) }

    def font_size(value) = (value if value.is_a?(Numeric) && Api::FONT_SIZES.cover?(value))
    def directory(value) = string(value)&.then { |path| path if path.start_with?("/") && !path.include?("\0") }
    def string(value) = (value if value.is_a?(String) && value.valid_encoding?)
  end
end
