# frozen_string_literal: true

module Obentou
  module Native
    # Finds and opens a shared library on any supported system.
    class Library
      DIRECTORIES = {
        macos: %w[/opt/homebrew/lib /opt/local/lib /usr/local/lib],
        linux: [],
        bsd: %w[/usr/local/lib /usr/pkg/lib /usr/X11R6/lib /usr/X11R7/lib /usr/lib]
      }.freeze

      attr_reader :name

      # +linux+ is the file that Linux distributions ship. The plain lib*.so is
      # only there when the development package is installed.
      def initialize(name, linux:, package: name, platform: Platform.current, directories: nil)
        @name = name
        @linux = linux
        @package = package
        @platform = platform
        @directories = directories || DIRECTORIES.fetch(platform)
      end

      def open
        require "fiddle"
        candidates.each do |candidate|
          return Fiddle.dlopen(candidate)
        rescue Fiddle::DLError
          next
        end
        raise MissingLibrary, "cannot load lib#{@name}: install the #{@package} package"
      end

      # File names to try, the best one first.
      def candidates
        case @platform
        when :macos then with_directories("lib#{@name}.dylib") + frameworks
        when :linux then [@linux, "lib#{@name}.so"]
        when :bsd then installed + ["lib#{@name}.so"]
        end
      end

      # Full paths of the files on BSD, the newest version first. Programs from
      # packages do not search every directory, and OpenBSD has no link without
      # a version. Other systems find a library by its name.
      def installed
        return [] unless @platform == :bsd

        files = @directories.flat_map do |directory|
          Dir.glob("lib#{@name}{,-2.0}.so*", base: directory).map { |file| File.join(directory, file) }
        end
        files.sort_by { |file| file[/\.so\.?(.*)\z/, 1].split(".").map(&:to_i) }.reverse
      end

      private

      def with_directories(file)
        @directories.map { |directory| File.join(directory, file) } + [file]
      end

      def frameworks = ["/Library/Frameworks/#{@name}.framework/#{@name}"]
    end
  end
end
