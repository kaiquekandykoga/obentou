# frozen_string_literal: true

require "fiddle"

module Obentou
  module Native
    # Declares C functions as methods of the module that includes it.
    module CFunctions
      POINTER = Fiddle::TYPE_VOIDP
      INT = Fiddle::TYPE_INT
      UINT = -Fiddle::TYPE_INT
      LONG = Fiddle::TYPE_LONG
      ULONG = -Fiddle::TYPE_LONG
      FLOAT = Fiddle::TYPE_FLOAT
      UCHAR = -Fiddle::TYPE_CHAR
      VOID = Fiddle::TYPE_VOID

      def self.included(library) = library.extend(self)

      # Calls keep Ruby's global lock, because taking it back after a short
      # call would add latency. Only functions that wait are +blocking+.
      # Attaching a name again replaces its function.
      def attach(name, address, arguments, result = VOID, blocking: false)
        functions = (@functions ||= {})
        known = functions.key?(name)
        functions[name] = Fiddle::Function.new(address, arguments, result, need_gvl: !blocking)
        define_singleton_method(name) { |*values| functions[name].call(*values) } unless known
      end
    end
  end
end
