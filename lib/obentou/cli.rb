# frozen_string_literal: true

require "optparse"

module Obentou
  # The command line.
  class Cli
    # What pictures begin with. The terminal can be on another computer, and
    # show more of them than this one can read.
    PICTURE = /\A(?:
      \x89PNG | GIF8[79]a | \xFF\xD8\xFF | BM | RIFF.{4}WEBP | II\*\x00 | MM\x00\* | .{4}ftyp(?:avi[fs]|hei[cx]|mif1) |
      \xFF\x0A | \x00{3}\x0CJXL | P[1-7]\s | qoif | \x00\x00\x01\x00 | \s*<(?:\?xml|!DOCTYPE\ssvg|svg)
    )/mnx
    # The terminal ignores longer sequences. Base64 needs four bytes for three,
    # and there is something before it.
    IMAGE_LIMIT = (Parser::STRING_LIMIT - 1024) / 4 * 3

    def initialize(arguments, output: $stdout, errors: $stderr, app: App)
      @arguments = arguments.dup
      @output = output
      @errors = errors
      @app = app
    end

    # Returns the exit status.
    def run
      case @arguments.first
      when "icat" then show_images(@arguments.drop(1))
      when "doctor" then Doctor.new(@output).run
      else run_terminal
      end
    rescue OptionParser::ParseError, Error => e
      @errors.puts "obentou: #{e.message}"
      e.is_a?(OptionParser::ParseError) ? 2 : 1
    end

    # The configuration file with the options of the command line applied.
    def config
      parse_options
      load_config
    end

    private

    def run_terminal
      parse_options
      return 0 if @finished

      @app.new(load_config) { load_config }.run
    end

    def load_config
      # Without an option, the file can also be written later.
      Config.load(@chosen ? @config_path : Config.default_path).tap do |config|
        if @font_size
          config.font(config.font_family, size: @font_size, line_height: config.line_height,
                                          ligatures: config.ligatures)
        end
        config.shell(*@command) if @command&.any?
      end
    end

    # The first word that is not an option starts the command, which has
    # options of its own.
    def parse_options
      rest = parse(parser, :order, @arguments)
      @command = rest if rest.any?
      raise OptionParser::MissingArgument, "-e" if @execute && rest.empty? && !@finished
    end

    # OptionParser needs valid text, but the name of a file can have any bytes.
    def parse(parser, method, arguments)
      rest = parser.public_send(method, arguments.map { |word| word.valid_encoding? ? word : word.b })
      rest.map { |word| to_text(word) }
    end

    def to_text(word) = word.encoding == Encoding::BINARY ? word.dup.force_encoding(Encoding::UTF_8) : word

    # A script can change the directory before the file is read again.
    def choose_config(path)
      @chosen = true
      @config_path = path && File.expand_path(to_text(path))
    rescue ArgumentError # The home of an unknown user.
      @config_path = path
    end

    def parser
      OptionParser.new do |options|
        options.banner = "Usage: obentou [options] [--] [command]\n       " \
                         "obentou icat FILE...    show images in the terminal\n       " \
                         "obentou doctor          check the system libraries"
        options.separator ""
        options.on("-c", "--config FILE", "read this configuration file") { |path| choose_config(path) }
        options.on("--no-config", "do not read a configuration file") { choose_config(nil) }
        options.on("--font-size SIZE", OptionParser::DecimalNumeric, "font size in points") do |size|
          @font_size = font_size(size)
        end
        options.on("-e", "run the command that follows") { @execute = true }
        options.on("-v", "--version", "show the version") { finish("obentou #{VERSION}") }
        options.on("-h", "--help", "show this help") { finish(options.to_s) }
      end
    end

    def font_size(size)
      return size if Api::FONT_SIZES.cover?(size)

      raise OptionParser::InvalidArgument.new(size.to_s, "(not in #{Api::FONT_SIZES})")
    end

    def finish(text)
      @output.puts text
      @finished = true
    end

    # As with cat, a file that cannot be read does not hide the others.
    def show_images(arguments)
      paths = parse(image_parser, :permute, arguments)
      return 0 if @finished
      raise Error, "icat needs at least one file" if paths.empty?

      paths.map { |path| show_image(path) }.all? ? 0 : 1
    end

    def image_parser
      OptionParser.new do |options|
        options.banner = "Usage: obentou icat FILE...    show images in the terminal"
        options.on("-h", "--help", "show this help") { finish(options.to_s) }
      end
    end

    def show_image(path)
      data = read_image(path) or return false
      @output.print "\e]1337;File=inline=1;size=#{data.bytesize}:#{[data].pack("m0")}\a\n"
      true
    end

    def read_image(path)
      data = File.open(path, "rb") { |file| file.read(IMAGE_LIMIT + 1) } || ""
      return data if data.bytesize <= IMAGE_LIMIT && picture?(data)

      @errors.puts "obentou: #{path} is #{data.bytesize > IMAGE_LIMIT ? "too large" : "not a picture"}"
    rescue SystemCallError => e
      @errors.puts "obentou: #{e.message}"
      nil
    end

    def picture?(data)
      data.match?(PICTURE) || (Native::SdlImage.load && !Native::SdlImage.decode(data).nil?)
    rescue Graphics::DecodeError
      false
    end
  end
end
