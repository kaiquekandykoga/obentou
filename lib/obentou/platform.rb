# frozen_string_literal: true

require "rbconfig"

module Obentou
  # Tells the supported operating systems apart.
  module Platform
    class << self
      def detect(host_os = RbConfig::CONFIG["host_os"])
        case host_os
        when /darwin/ then :macos
        when /linux/ then :linux
        when /bsd|dragonfly/ then :bsd
        else raise Error, "unsupported operating system: #{host_os}"
        end
      end

      def current = @current ||= detect
      def macos? = current == :macos

      # The other BSDs tell about processes in their own ways.
      def freebsd?(host_os = RbConfig::CONFIG["host_os"]) = host_os.start_with?("freebsd")

      # The program that opens a URL or a file with its default application.
      def opener = macos? ? "open" : "xdg-open"
    end
  end
end
