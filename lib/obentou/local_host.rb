# frozen_string_literal: true

require "etc"

module Obentou
  # Tells this computer from others by its name. The library for sockets knows
  # the name too, but takes much longer to load.
  class LocalHost
    # The block returns the name of now.
    def initialize(&name)
      @name = name || -> { Etc.uname[:nodename] }
      @first_name = @name.call
    end

    # Shells give the short or the full name, and the one from their own start: a
    # network can give a Mac another one. +host+ can be any bytes.
    def call(host)
      label = first_label(host)
      !label.empty? && [@first_name, @name.call].any? { |name| first_label(name) == label }
    end

    private

    def first_label(name) = name.b.downcase[/\A[^.]*/]
  end
end
