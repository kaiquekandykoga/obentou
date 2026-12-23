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

    SHELLS = %w[zsh bash fish].freeze
    # The output is evaluated by the shell.
    FISH = "# fish 4 and newer mark their prompts themselves: there is nothing to do."

    # Without +app+, the application is loaded when it is needed.
    def initialize(arguments, output: $stdout, errors: $stderr, app: nil)
      @arguments = arguments.dup
      @output = output
      @errors = errors
      @app = app
    end

    # Returns the exit status.
    def run
      case @arguments.first
      when "icat" then show_images(@arguments.drop(1))
      when "shell-integration" then print_shell_integration(@arguments.drop(1))
      when "doctor" then run_doctor(@arguments.drop(1))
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

      config, problem = first_config
      (@app || App).new(config, config_path:, problem:, command_required: !@command.nil?) { load_config }.run
    end

    # Without an option, the file can also be written later.
    def config_path = @chosen ? @config_path : Config.default_location

    # Without its usual configuration, the terminal still opens and tells why.
    # A file that was asked for has to work.
    def first_config
      [load_config, nil]
    rescue Config::Invalid => e
      raise if @chosen

      [apply_options(Config.new), e.message]
    end

    def load_config
      apply_options(Config.load(@chosen ? @config_path : Config.default_path))
    end

    def apply_options(config)
      if @font_size
        config.font(config.font_family, size: @font_size, line_height: config.line_height,
                                        ligatures: config.ligatures)
      end
      config.shell(*@command) if @command
      config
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
                         "obentou shell-integration SHELL    mark prompts and commands, for zsh and bash\n       " \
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

    def print_shell_integration(arguments)
      parser = help_parser("Usage: obentou shell-integration zsh|bash    show what the shell has to run\n\n" \
                           "At the end of ~/.zshrc or ~/.bashrc: eval \"$(obentou shell-integration zsh)\"")
      shell, *others = parse(parser, :permute, arguments)
      return 0 if @finished
      raise Error, "shell-integration needs one of #{SHELLS.join(", ")}" if others.any? || !SHELLS.include?(shell)

      @output.puts shell == "fish" ? FISH : File.read("#{__dir__}/shell_integration/obentou.#{shell}")
      0
    end

    def run_doctor(arguments)
      rest = parse(help_parser("Usage: obentou doctor    check the system libraries"), :permute, arguments)
      return 0 if @finished
      raise Error, "doctor takes no arguments" if rest.any?

      Doctor.new(@output).run
    end

    # As with cat, a file that cannot be read does not hide the others.
    def show_images(arguments)
      paths = parse(help_parser("Usage: obentou icat FILE...    show images in the terminal"), :permute, arguments)
      return 0 if @finished
      raise Error, "icat needs at least one file" if paths.empty?

      paths.map { |path| show_image(path) }.all? ? 0 : 1
    end

    def help_parser(banner)
      OptionParser.new do |options|
        options.banner = banner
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
      # The message of +e+ has the function of Ruby that failed. A new one has only the text of the system.
      @errors.puts "obentou: #{path}: #{e.class.new.message}"
      nil
    end

    def picture?(data)
      data.match?(PICTURE) || (Native::SdlImage.load && !Native::SdlImage.decode(data).nil?)
    rescue Graphics::DecodeError
      false
    end
  end
end
