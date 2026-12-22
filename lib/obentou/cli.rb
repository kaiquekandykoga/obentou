# frozen_string_literal: true

require "optparse"

module Obentou
  # The command line.
  class Cli
    def initialize(arguments, output: $stdout, errors: $stderr, app: App)
      @arguments = arguments.dup
      @output = output
      @errors = errors
      @app = app
      @config_path = Config.default_path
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
      Config.load(@config_path).tap do |config|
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
      rest = parser.order(@arguments)
      @command = rest if rest.any?
      raise OptionParser::MissingArgument, "-e" if @execute && rest.empty? && !@finished
    end

    def parser
      OptionParser.new do |options|
        options.banner = "Usage: obentou [options] [--] [command]\n       " \
                         "obentou icat FILE...    show images in the terminal\n       " \
                         "obentou doctor          check the system libraries"
        options.separator ""
        options.on("-c", "--config FILE", "read this configuration file") { |path| @config_path = path }
        options.on("--no-config", "do not read a configuration file") { @config_path = nil }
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
      paths = image_parser.permute(arguments)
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
      File.binread(path)
    rescue SystemCallError => e
      @errors.puts "obentou: #{e.message}"
      nil
    end
  end
end
