# frozen_string_literal: true

require "optparse"

module Obentou
  # The command line.
  class Cli
    autoload :PaneImages, "#{__dir__}/cli/pane_images"

    # XML can be anything: its first element has to be a picture. Each part that
    # can come before it is read once, whatever follows.
    SVG = %r{(?:\xEF\xBB\xBF)?(?>
      \s+ | <\?.*?\?> | <!--.*?--> | <!DOCTYPE\s[^\[>]*+(?:\[.*?\]\s*+)?>
    )*+<(?:[\w.-]++:)?svg[\s/>]}mnx
    # Text can begin with "P1" too, but after it a picture has its width, or the
    # name of a value.
    NETPBM = /P[1-6]\s(?:\s|\#[^\r\n]*+[\r\n])*+\d++\s | P7\r?\n\s*+(?:\#|WIDTH|HEIGHT|DEPTH|MAXVAL|TUPLTYPE)/nx
    # What pictures begin with. The terminal can be on another computer, and
    # show more of them than this one can read.
    PICTURE = /\A(?:
      \x89PNG | GIF8[79]a | \xFF\xD8\xFF | BM | RIFF.{4}WEBP | II\*\x00 | MM\x00\* |
      .{4}ftyp(?:avi[fs]|hei[cxms]|hev[cxms]|m[is]f1) | \xFF\x0A | \x00{3}\x0CJXL | qoif |
      \x00\x00\x01\x00 | #{NETPBM} | #{SVG}
    )/mnx
    # So many bytes are enough to know a picture.
    BEGINNING = 64 * 1024
    # The terminal ignores longer sequences. Base64 needs four bytes for three,
    # and there is something before it.
    IMAGE_LIMIT = (Parser::STRING_LIMIT - 1024) / 4 * 3

    SHELLS = %w[zsh bash fish].freeze
    # The output is evaluated by the shell.
    FISH = "# fish 4.1 and newer mark their prompts and commands themselves: there is nothing to do."

    REMOTE_HELP = <<~'TEXT'
      Usage: obentou @ COMMAND    control the terminal from a program inside it

        send-text TEXT          type a text. In it, \n, \r, \t, \e and \\ stand for a
                                line break, return, tab, escape and one backslash
        get-text                print what the screen shows
            --last-output       print the output of the last command that has ended
            --selection         print the selected text
        list-commands           print what has run in the shell, as one JSON object per line
        set-theme NAME          change the colors
        set-font-size SIZE      change the size of the font
        notify TEXT             show a notification of the desktop
            --title TITLE       with this title
        clear                   remove everything but the current line
        screenshot FILE         save what the window shows as a PNG file

      The configuration has to allow it: config.remote_control true

    TEXT
    # What follows a command.
    REMOTE_COMMANDS = {
      "send-text" => "TEXT", "get-text" => nil, "list-commands" => nil, "set-theme" => "NAME",
      "set-font-size" => "SIZE", "notify" => "TEXT", "clear" => nil, "screenshot" => "FILE"
    }.freeze
    ESCAPES = { '\n' => "\n", '\r' => "\r", '\t' => "\t", '\e' => "\e", "\\\\" => "\\" }.freeze

    # Ruby reads more than people write, as 0x10 and 1_0.
    NUMBER = /\A[-+]?(?:\d+(?:\.\d+)?|\.\d+)(?:e[-+]?\d+)?\z/i

    # Without +app+, +remote+ and +tmux+, the application, the client of a running
    # one and the questions to tmux are loaded when they are needed.
    def initialize(arguments, output: $stdout, errors: $stderr, environment: ENV, app: nil, remote: nil,
                   tmux: nil)
      @arguments = arguments.dup
      @output = output
      @errors = errors
      @environment = environment
      @app = app
      @remote = remote
      @tmux = tmux
    end

    # Returns the exit status.
    def run
      answer || run_terminal
    rescue OptionParser::ParseError, Error => e
      @errors.puts "obentou: #{e.message}"
      e.is_a?(OptionParser::ParseError) ? 2 : 1
    rescue Interrupt
      130
    end

    # The configuration file with the options of the command line applied.
    def config
      parse_options
      load_config
    end

    private

    # Does what needs no window, and returns the exit status. Without one, the
    # terminal has to run: its broken pipes are not those of our output.
    def answer
      status = case @arguments.first
               when "icat" then show_images(@arguments.drop(1))
               when "shell-integration" then print_shell_integration(@arguments.drop(1))
               when "tmux-config" then print_tmux_config(@arguments.drop(1))
               when "@" then control_terminal(@arguments.drop(1))
               when "doctor" then run_doctor(@arguments.drop(1))
               else read_options
               end
      @output.flush # What is kept until the program ends would fail there.
      status
    rescue Errno::EPIPE
      0 # Nobody wants to read the rest.
    end

    def read_options
      parse_options
      0 if @finished
    end

    def run_terminal
      config, problem = first_config
      # A window for one command is not the terminal that the user comes back to.
      saved_state = SavedState.new unless @command
      (@app || App).new(config, config_path:, problem:, command_required: !@command.nil?, saved_state:) do
        load_config
      end.run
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
                         "obentou tmux-config     print what ~/.tmux.conf needs for this terminal\n       " \
                         "obentou @ COMMAND       control the terminal from a program inside it\n       " \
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

    def print_tmux_config(arguments)
      rest = parse(help_parser("Usage: obentou tmux-config    print what tmux has to know about the terminal\n\n" \
                               "Once: obentou tmux-config >> ~/.tmux.conf"), :permute, arguments)
      return 0 if @finished
      raise Error, "tmux-config takes no arguments" if rest.any?

      @output.puts Tmux::Configuration::TEXT
      0
    end

    # A mistake in the command line is found without the terminal.
    def control_terminal(arguments)
      name, *words = parse(help_parser(REMOTE_HELP), :order, arguments)
      request = remote_request(name, words) unless @finished
      return 0 if @finished

      path = (Tmux::WindowSocket.path(@environment, tmux: tmux) if in_tmux?) ||
             @environment.fetch(RemoteControl::VARIABLE, "")
      raise Error, "@ only works inside obentou: #{RemoteControl::VARIABLE} is not set" if path.empty?

      print_result((@remote || RemoteControl::Client).new(path).call(name, request))
      0
    end

    def tmux = @tmux || Tmux
    def in_tmux? = !@environment.fetch("TMUX", "").empty?

    # Returns the arguments of a command for the terminal.
    def remote_request(name, words)
      raise OptionParser::MissingArgument, "COMMAND" unless name

      expected = REMOTE_COMMANDS.fetch(name) { reject(name, "known: #{REMOTE_COMMANDS.keys.join(", ")}") }
      options = {}
      word, *others = parse(remote_parser(name, options), :permute, words)
      return if @finished
      raise OptionParser::MissingArgument, expected if expected && !word

      others.unshift(word) if word && !expected
      raise OptionParser::NeedlessArgument, others.first if others.any?

      { **remote_arguments(name, check_text(word)), **options }
    end

    def remote_parser(name, options)
      help_parser(REMOTE_HELP).tap do |parser|
        case name
        when "get-text"
          %w[last-output selection].each { |source| parser.on("--#{source}") { choose_source(options, source) } }
        when "notify"
          parser.on("--title TITLE") { |title| options[:title] = check_text(to_text(title)) }
        end
      end
    end

    def choose_source(options, source)
      raise OptionParser::NeedlessArgument if options[:source]

      options[:source] = source
    end

    def remote_arguments(name, word)
      case name
      when "send-text" then { text: word.gsub(/\\[nrte\\]/, ESCAPES) }
      when "notify" then { text: word }
      when "set-theme" then { name: word }
      when "set-font-size" then { size: number(word) }
      # The terminal is in another directory.
      when "screenshot" then { path: check_text(File.absolute_path(word)) }
      else {}
      end
    end

    # JSON has only UTF-8.
    def check_text(word) = word.nil? || word.valid_encoding? ? word : reject(word, "not UTF-8")

    def number(word)
      reject(word, "not a number") unless word.match?(NUMBER)
      number = Integer(word, 10, exception: false) || Float(word)
      number.finite? ? number : reject(word, "not a number")
    end

    def reject(word, reason) = raise(OptionParser::InvalidArgument.new(word, "(#{reason})"))

    # Only some commands have a result.
    def print_result(result)
      case result
      when Array then result.each { |line| @output.puts RemoteControl::Protocol.write(line) }
      when String then @output.puts result
      end
    end

    def run_doctor(arguments)
      rest = parse(help_parser("Usage: obentou doctor    check the system libraries"), :permute, arguments)
      return 0 if @finished
      raise Error, "doctor takes no arguments" if rest.any?

      Doctor.new(@output, environment: @environment).run
    end

    # As with cat, a file that cannot be read does not hide the others.
    def show_images(arguments)
      paths = parse(help_parser("Usage: obentou icat FILE...    show images in the terminal"), :permute, arguments)
      return 0 if @finished
      raise Error, "icat needs at least one file" if paths.empty?

      @pane_images = PaneImages.new(tmux.server(@environment), tmux.pane(@environment), @output) if in_tmux?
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
      return show_in_pane(path, data) if @pane_images

      @output.print "\e]1337;File=inline=1;size=#{data.bytesize}:#{[data].pack("m0")}\a\n"
      true
    end

    def show_in_pane(path, data)
      @pane_images.show(data)
      true
    rescue Graphics::DecodeError => e
      @errors.puts "obentou: #{path}: #{e.message}"
      false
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
      data.byteslice(0, BEGINNING).match?(PICTURE) || (Native::SdlImage.load && !Native::SdlImage.decode(data).nil?)
    rescue Graphics::DecodeError
      false
    end
  end
end
