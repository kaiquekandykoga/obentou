# frozen_string_literal: true

require_relative "c_functions"

module Obentou
  module Native
    # Reads the settings of macOS. The functions belong to C, so there are no
    # autoreleased objects, only those that a "Copy" function gives us.
    module CoreFoundation
      include CFunctions

      PATH = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"
      UTF8 = 0x08000100

      FUNCTIONS = {
        CFStringCreateWithCString: [[POINTER, POINTER, UINT], POINTER],
        CFPreferencesCopyAppValue: [[POINTER, POINTER], POINTER], CFPreferencesAppSynchronize: [[POINTER], UCHAR],
        CFEqual: [[POINTER, POINTER], UCHAR], CFRelease: [[POINTER], VOID]
      }.freeze

      class << self
        def load
          return self if @strings

          handle = Fiddle.dlopen(PATH)
          FUNCTIONS.each { |name, signature| attach(name, handle[name.to_s], *signature) }
          @strings = {}
          self
        end

        # Whether a setting has this text now. Without a value of its own, a
        # program has the one of the whole system.
        def preference?(key, text, application: "obentou")
          application = string(application)
          self.CFPreferencesAppSynchronize(application)
          value = self.CFPreferencesCopyAppValue(string(key), application)
          return false if value.null?

          equal = self.CFEqual(value, string(text)) != 0
          self.CFRelease(value)
          equal
        end

        private

        # These few strings are kept forever.
        def string(text) = @strings[text] ||= self.CFStringCreateWithCString(nil, text, UTF8)
      end
    end
  end
end
