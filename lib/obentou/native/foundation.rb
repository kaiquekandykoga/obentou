# frozen_string_literal: true

require_relative "c_functions"

module Obentou
  module Native
    # Changes settings of macOS for this process only. Nothing is written to the
    # preferences of the user.
    module Foundation
      include CFunctions

      RUNTIME = "/usr/lib/libobjc.A.dylib"
      PATH = "/System/Library/Frameworks/Foundation.framework/Foundation"
      # The settings from the command line, which count more than all others.
      ARGUMENTS = "NSArgumentDomain"

      FUNCTIONS = {
        objc_getClass: [[POINTER], POINTER], sel_registerName: [[POINTER], POINTER],
        objc_autoreleasePoolPush: [[], POINTER], objc_autoreleasePoolPop: [[POINTER], VOID]
      }.freeze

      # objc_msgSend takes the arguments of the method that it calls. It cannot
      # be declared as variadic, since arm64 passes those arguments differently.
      MESSAGES = {
        get: [[POINTER, POINTER], POINTER], get_with: [[POINTER, POINTER, POINTER], POINTER],
        set: [[POINTER, POINTER, POINTER, POINTER], VOID]
      }.freeze

      class << self
        def load
          return self if @loaded

          Fiddle.dlopen(PATH) # Its classes are found through the runtime.
          runtime = Fiddle.dlopen(RUNTIME)
          FUNCTIONS.each { |name, signature| attach(name, runtime[name.to_s], *signature) }
          MESSAGES.each { |name, signature| attach(name, runtime["objc_msgSend"], *signature) }
          @loaded = true
          self
        end

        # Turns a setting off, whatever the user or the system has chosen.
        def turn_off(setting)
          release_afterwards do
            defaults = get(class_named("NSUserDefaults"), selector("standardUserDefaults"))
            domain = string(ARGUMENTS)
            settings = copy(get_with(defaults, selector("volatileDomainForName:"), domain))
            set(settings, selector("setObject:forKey:"), string("NO"), string(setting))
            set(defaults, selector("setVolatileDomain:forName:"), settings, domain)
          end
        end

        private

        # Every object in the block is autoreleased, and so freed at its end.
        def release_afterwards
          pool = objc_autoreleasePoolPush
          yield
          nil
        ensure
          objc_autoreleasePoolPop(pool) if pool
        end

        # A dictionary that can change. There may be none to copy.
        def copy(dictionary)
          dictionary = get(class_named("NSDictionary"), selector("dictionary")) if dictionary.null?
          get(get(dictionary, selector("mutableCopy")), selector("autorelease"))
        end

        def class_named(name) = objc_getClass(name)
        def selector(name) = sel_registerName(name)
        def string(text) = get_with(class_named("NSString"), selector("stringWithUTF8String:"), text)
      end
    end
  end
end
