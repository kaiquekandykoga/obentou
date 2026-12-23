# frozen_string_literal: true

module Obentou
  # Tells that the files of a configuration have changed. It has no clock: every
  # call of changed? looks at them once.
  class ConfigWatch
    # +path+ is the configuration, which can be written later, or nil. The block
    # returns the other files that it was read from.
    def initialize(path, &others)
      @path = path
      @others = others
      @known = stamps
    end

    # True once for every change. An editor can empty a file before it writes, or
    # remove it, so two looks in a row have to see the same.
    def changed?
      seen = @known.to_h { |file, stamp| [file, stamp_of(file) || stamp] }
      settled = seen == @seen
      @seen = seen
      return false if !settled || seen == @known || stamp_of(@path).nil?

      @known = seen
      true
    end

    # Runs the block, which reads the files. What has changed before it is known
    # then, but not what changes in the meantime.
    def reading
      before = stamps
      yield
    ensure
      after = stamps
      @known = after.merge(before.slice(*after.keys)) if before
    end

    private

    def stamps = [*@path, *@others.call].to_h { |file| [file, stamp_of(file)] }

    # Another file can take the place of one, with the same time and size. A file
    # that is missing has no stamp.
    def stamp_of(file)
      stat = File.stat(file)
      [stat.mtime, stat.size, stat.ino] if stat.file?
    rescue SystemCallError, ArgumentError # No file can have a NUL byte in its name.
      nil
    end
  end
end
