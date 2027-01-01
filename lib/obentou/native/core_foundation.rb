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
      SINT64 = 4
      INPUT_SOURCE_HOTKEYS = %w[60 61].freeze # The previous and the next input source.

      FUNCTIONS = {
        CFStringCreateWithCString: [[POINTER, POINTER, UINT], POINTER],
        CFPreferencesCopyAppValue: [[POINTER, POINTER], POINTER], CFPreferencesAppSynchronize: [[POINTER], UCHAR],
        CFEqual: [[POINTER, POINTER], UCHAR], CFRelease: [[POINTER], VOID],
        CFGetTypeID: [[POINTER], ULONG], CFDictionaryGetTypeID: [[], ULONG], CFArrayGetTypeID: [[], ULONG],
        CFNumberGetTypeID: [[], ULONG], CFBooleanGetTypeID: [[], ULONG],
        CFDictionaryGetValue: [[POINTER, POINTER], POINTER],
        CFArrayGetCount: [[POINTER], LONG], CFArrayGetValueAtIndex: [[POINTER, LONG], POINTER],
        CFNumberGetValue: [[POINTER, LONG, POINTER], UCHAR], CFBooleanGetValue: [[POINTER], UCHAR]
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
          copy_preference(key, application) { |value| !value.null? && self.CFEqual(value, string(text)) != 0 }
        end

        # The enabled shortcuts that switch the input source, each as
        # [character, key code, flags]. Entries of an unknown form are left out.
        def input_source_shortcuts(application: "com.apple.symbolichotkeys")
          copy_preference("AppleSymbolicHotKeys", application) do |hotkeys|
            INPUT_SOURCE_HOTKEYS.filter_map { |id| shortcut(entry(hotkeys, id)) }
          end
        end

        private

        # Gives the value to the block, a null pointer when there is none, and
        # releases it after that. What is inside of the value is only borrowed.
        def copy_preference(key, application)
          application = string(application)
          self.CFPreferencesAppSynchronize(application)
          value = self.CFPreferencesCopyAppValue(string(key), application)
          yield value
        ensure
          self.CFRelease(value) if value && !value.null?
        end

        def shortcut(hotkey)
          return unless enabled?(entry(hotkey, "enabled"))

          parameters = entry(entry(hotkey, "value"), "parameters")
          return unless type?(parameters, self.CFArrayGetTypeID) && self.CFArrayGetCount(parameters) >= 3

          numbers = Array.new(3) { |index| integer(self.CFArrayGetValueAtIndex(parameters, index)) }
          numbers if numbers.all?
        end

        def enabled?(value)
          return self.CFBooleanGetValue(value) != 0 if type?(value, self.CFBooleanGetTypeID)

          integer(value).to_i != 0
        end

        # Each of these takes any value, also a null pointer. CoreFoundation
        # ends the process when a function gets an object of another type.
        def entry(dictionary, key)
          return Fiddle::NULL unless type?(dictionary, self.CFDictionaryGetTypeID)

          self.CFDictionaryGetValue(dictionary, string(key))
        end

        def integer(value)
          return unless type?(value, self.CFNumberGetTypeID)

          number = "\0" * Fiddle::SIZEOF_INT64_T
          number.unpack1("q") if self.CFNumberGetValue(value, SINT64, number) != 0
        end

        def type?(value, type) = !value.null? && self.CFGetTypeID(value) == type

        # These few strings are kept forever.
        def string(text) = @strings[text] ||= self.CFStringCreateWithCString(nil, text, UTF8)
      end
    end
  end
end
