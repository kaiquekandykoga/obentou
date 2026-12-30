# frozen_string_literal: true

module Obentou
  module Input
    # Gives a short label to everything on the screen that is worth opening or
    # copying, so that a few keys choose it.
    class Hints
      # +kind+ is :link, :pattern, :ip, :path or :hash, and +pattern+ the one of
      # the user that found it. +row+ is absolute.
      Hint = Data.define(:label, :kind, :text, :row, :column, :pattern)

      # The keys that the fingers rest on.
      LETTERS = %w[a s d f g h j k l].freeze
      # In seconds, for one pattern of the user and one line.
      PATTERN_LIMIT = 0.02

      OCTET = /25[0-5]|2[0-4]\d|1\d\d|\d?\d/
      IPV4 = /(?:(?:#{OCTET})\.){3}(?:#{OCTET})/
      IP = /(?<![\w.])#{IPV4}(?::\d{1,5})?(?!\w|\.\w)/
      # Of version 6. Whether it is one shows only when its parts are counted. The
      # brackets are for the port: without one, they are around the address.
      IPV6_PARTS = /(?=\h{0,4}:\h{0,4}:)[\h:.]++(?:%[\w-]++(?:\.[\w-]++)*+)?/
      IPV6 = /(?<![\p{Alnum}_:.])(?:\[#{IPV6_PARTS}\]:\d{1,5}|#{IPV6_PARTS})(?![\p{Alnum}_])/
      # What a sentence puts after an address, but not the "::" at its end.
      IPV6_END = /(?<!\.)\.+\z|(?<!:):\z/
      IPV6_LENGTH = 45
      HASH = /(?<![\p{Alnum}_-])(?:[0-9a-f]{128}|[0-9a-f]{96}|[0-9a-f]{64}|[0-9a-f]{7,40})(?![\p{Alnum}_-])/
      # In a diff, all of them are hashes, and one of a merge has more.
      HASHES = /(?<=\Aindex\x20)(?:#{HASH},)*+#{HASH}\.\.#{HASH}|#{HASH}(?:\.\.\.?#{HASH})?/
      # What git writes for a file that does not exist.
      NULL_ID = /\A0+\z/
      NAME = '[\p{L}\p{M}\p{N}_.@%+~\-]'
      # Of a shell. A path that begins without it would be another one.
      VARIABLE = /\$(?:[A-Za-z_]\w*+|\{[A-Za-z_]\w*+\})/
      # What a shell needs a backslash before. Those that have a meaning in regular
      # expressions too, as "|", are not here.
      ESCAPABLE = /[ &'"!$;,=(\[{#]/
      # Shows that the sign before is inside a path, and not after it.
      INSIDE = %r{(?=\.*+(?:(?!\.)#{NAME}|[/$]|\\#{ESCAPABLE}))}
      ESCAPED = /\\(?![(\[{])#{ESCAPABLE}#{INSIDE}/
      WORD = /#{NAME}|#{VARIABLE}|#{ESCAPED}/
      # The place in a file, as some compilers write it.
      PLACE = /[(\[]\d++[)\]](?!#{INSIDE})/
      # Only braces have slashes and commas in them: "a(b/c)" is a call.
      BRACKETS = lambda do |word|
        %r{\((?:#{word})++\)|\[(?:#{word})++\]|\{(?:#{word}|[,/])++\}|
           \\\((?:#{word})++\\\)|\\\[(?:#{word})++\\\]|\\\{(?:#{word}|[,/])++\\\}}x
      end
      # Brackets that are closed in a path belong to it, also with others in them.
      BRACKETED = /(?!#{PLACE})#{BRACKETS.call(/#{WORD}|#{BRACKETS.call(WORD)}/)}/
      # Before the first slash, brackets can be around the path, or those of a call.
      FIRST_NAME = %r{(?!#{ESCAPED})(?:#{WORD}|(?<!\$)#{BRACKETED}(?=/))++}
      # Inside a name, as in "/data/year=2024". What has a root after it is another path.
      EQUALS = %r{(?<=#{NAME})=(?=#{NAME})(?!~|\.\.?/)}
      # How git writes the old and the new name of what is not the same in two paths.
      RENAMED_PART = %r{(?:#{NAME}|[/()\[\]$]|\x20(?!=>|[\x20\}]))*+}
      RENAMED = /\{#{RENAMED_PART}\x20=>\x20#{RENAMED_PART}\}/
      # Without a directory before it, a slash has to follow. Else it is code.
      RENAMED_FIRST = %r{(?<![\p{Alnum}_)\]\}$/.-])#{RENAMED}(?=/)}
      # A slash is left out with a name that has become empty.
      NEW_NAME = %r{\{[^{}]*\x20=>\x20(?:\}/|([^{}]*)\})}
      OTHER_NAMES = %r{/(?:#{WORD}|/|#{EQUALS}|#{BRACKETED}|(?<=/)#{RENAMED}(?![\p{Alnum}_]))*+}
      # What logs have after the name that grep prints. It is not the number of a line.
      DATE = %r{\d{4}(?:-\d\d-|/\d\d/)\d\d(?!\d)}
      TIME = /(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?!:?\d)/
      NUMBER = /:(?!#{DATE}|#{TIME})\d+/
      # What grep prints before a line that is near one it has found, as "lib/a.rb-12-".
      # A dash can be in a name too, so only a file with an extension counts.
      CONTEXT_END = %r{(?<=[^./])\.\p{L}[\p{L}\p{N}]*+-(?!#{DATE})\d++-}
      CONTEXT_NAME = /(?!#{CONTEXT_END})(?:#{WORD}|#{BRACKETED})/
      CONTEXT = %r{\A(?:#{CONTEXT_NAME})*+/(?:#{CONTEXT_NAME}|/)*+#{CONTEXT_END}}
      PATH = /#{CONTEXT}|(?:#{RENAMED_FIRST}#{OTHER_NAMES}|#{FIRST_NAME}(?:#{OTHER_NAMES})?|#{OTHER_NAMES})
              (?:#{NUMBER}(?:#{NUMBER})?)?/x
      # An image of a container, with its version or its digest. After the name of a
      # file, or without anything but digits, a version is the number of a line.
      IMAGE_NAME = /[a-z0-9][a-z0-9._-]*+/
      VERSION = /(?!#{DATE}|\d++(?:-\d++)?(?![.-]?\w))\d\w*+(?:[.-]\w++)*+/
      # A word is a version when a computer comes first, and "latest" always.
      REGISTRY = %r{(?:(?:[a-z0-9-]++\.)++[a-z][a-z]++|localhost|[a-z0-9][a-z0-9.-]*+:\d{1,5})/}
      IMAGE_PATH = %r{#{IMAGE_NAME}(?::\d{1,5})?/(?:#{IMAGE_NAME}/)*+}
      NO_FILE = /(?![a-z0-9._-]*\.[a-z][a-z0-9]*:)/
      IMAGE = %r{(?<![\p{Alnum}_.@%~+\-/\\])(?=[\d._/-]*+(?::\d++/[\d._/-]*+)?[a-z])
                 (?:#{IMAGE_PATH}(?:#{IMAGE_NAME}(?::\w[\w.-]*+)?@sha256:\h++|
                                    #{NO_FILE}#{IMAGE_NAME}:(?:#{VERSION}|latest))|
                    (?=#{REGISTRY})#{IMAGE_PATH}#{NO_FILE}#{IMAGE_NAME}:[A-Za-z_]\w*+(?:[.-]\w++)*+)(?![\w/])}x
      # A file on another computer, as git and scp write it. With a root it looks like
      # the prompt of a shell. The sign before it is the one of a changed line.
      REMOTE = %r{(?:(?<![\p{Alnum}_.@%~+\-/])|(?<=\A[+-]))[\p{Alnum}_][\p{Alnum}_.+-]*+@[\p{Alnum}_.-]++:
                  (?![~$/])#{FIRST_NAME}(?:#{OTHER_NAMES})?}x
      # The rest of an address of any kind, as "postgres://user:password@host/name".
      # There can be examples in it, as "<user>", and more than one host. Before the
      # "@", every sign can belong to a password.
      ADDRESS_SIGN = /(?![,|()\[\]{}])#{LinkFinder::SIGN}/
      ADDRESS = %r{://(?:(?:(?![/@])#{LinkFinder::SIGN})++@)?
                   (?:#{ADDRESS_SIGN}|\(#{ADDRESS_SIGN}*+\)|\[#{ADDRESS_SIGN}*+\]|\{#{ADDRESS_SIGN}*+\}|
                      <[\w.-]++>(?=[:@/])|,(?=[\p{Alnum}.-]++:\d++[,/]))++}x
      # One without a scheme, as "localhost:3000/admin". What looks like the name of a
      # computer can be a file with the number of a line, but few are that long.
      COMPUTER = /localhost:\d{1,5}|#{IPV4}:\d{1,5}|
                  (?:\p{Alnum}[\p{Alnum}-]*+\.)++\p{L}[\p{Alnum}-]++:(?!#{DATE})(?:80|443|\d{4,5})/x
      PAGE = %r{(?<![\p{Alnum}_.@%~+\-/\\])(?:#{COMPUTER})/
                (?:#{ADDRESS_SIGN}|\(#{ADDRESS_SIGN}*+\)|\[#{ADDRESS_SIGN}*+\]|\{#{ADDRESS_SIGN}*+\})++}x
      PAGE_END = /(?<![#{LinkFinder::PUNCTUATION}])[#{LinkFinder::PUNCTUATION}]+\z/
      # Things with a slash that are no paths: a module inside Node, the port of a
      # protocol, the version of HTTP, and how much there is in a second.
      ALONE = %r{(?![\p{Alnum}_/-]|\.\p{Alnum})}
      NO_PATH = %r{(?<![\p{Alnum}_./-])
                   (?:node:(?=\p{L})[\w./-]++(?::\d++)*+|
                      (?:\d{1,5}(?:-\d{1,5})?/(?i:tcp|udp|sctp)|HTTP/\d(?:\.\d)?|
                         \d(?>[\d.,]{0,15})\x20?\p{L}{1,12}/s)#{ALONE})}x
      # Where Python or OCaml was. Without the blanks before it, it can be about
      # something else.
      TRACE = /(?<!\p{Alnum})(?<blanks>\x20\x20)?+File\x20"(?!<)[^"[:cntrl:]]++",\x20lines?\x20\d++
               (?(<blanks>)|(?=,\x20in\x20|(?:-\d++)?,\x20characters\x20))/x
      # A path with a root, in quotes that no word is in the middle of. The backslash is
      # there when the quotes are in a string.
      QUOTED = %r{(?<!\p{Alnum})(?<quote>\\?["'])(?<path>(?:~|\.{0,2}|#{VARIABLE})/
                  (?:(?!\k<quote>)[^"'<>|;*?[:cntrl:]])++)(?<!\\)\k<quote>(?!\p{Alnum})}x
      # Signs of a command and what it gets, of a list of paths, or of a sentence.
      COMMAND = %r{\x20(?:[-/~$.&\x20]|\z)|:[/~$.]|//|[:,]\x20|[^./]\.\p{L}[\p{L}\p{N}]*+\x20|
                   \A[^\x20]*/(?:\.?bin|sbin)/[^/\x20]+\x20}x
      BLANK_IN_NAME = %r{\x20[^/]*\z}
      EXTENSION = /[^.]\.\d?\p{L}[\p{L}\p{N}]*\z/
      # Of HTML and XML.
      TAG = %r{</\p{L}[\p{L}\p{N}:_.-]*+>|<\p{L}[\p{L}\p{N}:_.-]*+/>}
      # Before a slash, the end of something that is not a path but belongs to it, as
      # "$(pwd)", a pattern of a shell, or the sign for what was left out.
      REST = /(?:[)}*?…]|[\p{Alnum})\]}]`)\z/
      # The same sign in the names that git shortens.
      SHORTENED = ".../"
      # Around bold text in Markdown. More text after them shows a pattern of a shell.
      STARS = /(?<![\p{Alnum}\/)\]}*])\*{1,3}\z/
      AFTER_STARS = %r{(?![*/]|\.?\p{Alnum})}
      # After it, two slashes are as good as one. Two at the beginning are a comment, or
      # come before the name of a computer.
      ROOT = %r{\A(?:/(?!/)|(?:~|\.\.?|#{VARIABLE})/)}
      # What a compiler has before a directory, as in "-I/usr/include".
      OPTION = %r{\A-[A-Za-z](?=(?:~|\.{0,2}|#{VARIABLE})/)}
      FILE_NAME = /[^.]\.\p{L}[\p{L}\p{N}]*\z|
                   \A(?:Rake|Gem|GNUmake|[Mm]ake|Docker|Container|Vagrant|Guard|Cap|Proc|Brew|Pod|Fast|
                         Jenkins|[Jj]ust)file\z/x
      # What a compiler writes after the name of a file. A call can look the same up to
      # the colon, and ends the line there when it is a condition.
      COMPILED = /\A\(\d++(?:,\d++)*+\)(?::\x20\S|\x20:\x20(?:fatal|error|warning|note)\b)/
      # What pytest writes after it.
      TESTED = /\A::[\p{L}_]/
      # Longer than the place in a file that a program writes.
      AFTER_NAME = 40
      # As long as the longest word of MESSAGES, with a blank and a letter around it.
      BEFORE_NAME = 8
      LAST_WORD = /\p{Alnum}++\x20\z/
      LINE = /((?>\d{1,9}))(?![\p{Alnum}_])/
      WITH_EXTENSION = %r{[^/]*+/.*#{EXTENSION}}
      # The place in a file, as the messages of programs write it after the name. In
      # a sentence it can be about something else, so the name, with the word before
      # it when there is one, has to look like the second pattern.
      MESSAGES = {
        # bash and dash, but not one without a script.
        /\A:\x20(?:line\x20#{LINE}(?=:)|#{LINE}:\x20(?=\S))/ => %r{(?<!/sh|/bash|/dash|/ksh|/zsh)\z},
        /\A:line\x20#{LINE}/ => //, # .NET
        /\A\x20on\x20line\x20#{LINE}/ => /\A(?:in\x20|#{WITH_EXTENSION})/, # PHP
        /\A\x20line\x20#{LINE}/ => /\A(?:(?:at|on)\x20|#{WITH_EXTENSION})/, # Perl and Terraform
        /\A\#L(?:#{LINE}|((?>\d{1,9}))C#{LINE})/ => EXTENSION, # GitHub
        /\A(?::\[#{LINE},#{LINE}\]|:\x20\(#{LINE},\x20#{LINE}\)(?=:))/ => %r{/} # Maven and Kotlin
      }.freeze
      # With the number of a line. A dot after a bracket or a quote is the one of a call.
      DOTFILE = /\A\.\p{L}[\p{L}\p{N}_-]*+:\d/
      BEFORE_DOTFILE = /(?<![^[:space:](\[<=`"'])(?<![^[:space:](\[<=][`"'])\z/
      # A line of a diff with names of files, and what git puts before those.
      DIFF = %r{\A(?:diff\x20--git\x20|Binary\x20files\x20|(?:---|\+\+\+)\x20"?[ab]/)}
      DIFF_PREFIX = %r{\A[ab]/(?=[^:/])}

      # Labels for so many hints, the short ones first. None is the beginning of
      # another one, so nothing has to end them.
      def self.names(count)
        return [] if count.zero?

        names = [""]
        used = 0
        while names.size - used < count || names.size == 1
          names.concat(LETTERS.map { |letter| "#{names[used]}#{letter}" })
          used += 1
        end
        names[used, count]
      end

      attr_reader :all

      # +patterns+ are regular expressions for other things to find.
      # +local_host+ tells whether a name is the one of this computer. With +panes+,
      # a text can go on in the next row of its pane, and ends at the border.
      def initialize(screen, patterns: [], panes: nil, local_host: FileAddress::LOCAL_HOST)
        @screen = screen
        @local_host = local_host
        @patterns = patterns.to_h do |pattern|
          [pattern, Regexp.new(pattern.source, pattern.options & 7, timeout: PATTERN_LIMIT)]
        end
        @typed = ""
        @all = label(panes ? panes.all.flat_map { |pane| find(pane, pane.left) } : find(screen))
      end

      def empty? = @all.empty?

      # What is left of the labels that begin with the typed letters, as
      # [row, column, text, :hint] in visible cells.
      def labels
        top = @screen.viewport_top
        fitting(@typed).filter_map do |hint|
          row = hint.row - top
          [row, hint.column, hint.label[@typed.length..], :hint] if row.between?(0, @screen.rows - 1)
        end
      end

      # Returns the hint when its label is complete. Other letters do nothing.
      def press(letter)
        typed = @typed + letter.downcase
        return if (hints = fitting(typed)).empty?

        @typed = typed
        hints.find { |hint| hint.label == typed }
      end

      # Takes the last letter back.
      def back = @typed = @typed.chop

      private

      def fitting(typed) = @all.select { |hint| hint.label.start_with?(typed) }

      # The new lines are at the bottom, so the labels begin there.
      def label(hints)
        hints = hints.sort_by { |hint| [-hint.row, hint.column] }
        texts = hints.map(&:text).uniq
        names = texts.zip(self.class.names(texts.size)).to_h
        hints.map { |hint| hint.with(label: names[hint.text]) }
      end

      # +area+ is the screen or a pane, and +left+ its first column.
      def find(area, left = 0)
        row = area.viewport_top
        visible = (row..(row + area.rows - 1))
        hints = []
        while visible.cover?(row) && (passage = Passage.at(area, row))
          find_in(passage, visible) { |hint| hints << hint.with(column: hint.column + left) }
          row = passage.last + 1
        end
        hints
      end

      # What comes first takes its text away from the others.
      def find_in(passage, visible)
        taken = Array.new(passage.text.bytesize)
        candidates(passage) do |kind, text, from, to, pattern|
          next from.upto(to - 1) { |offset| taken[offset] ||= kind || :all } unless text
          next if taken[from...to].any? { |owner| owner == :all || owner == kind }

          taken.fill(:all, from...to)

          row, column = passage.cells(from, to).find { |cells| visible.cover?(cells[0]) }
          yield Hint.new(label: "", kind:, text:, row:, column:, pattern:) if row
        end
      end

      # Yields what a hint needs, and the part of the text that it is about. A part
      # that has nil as its text is not for others of its kind, or for none at all.
      def candidates(passage, &)
        hyperlinks(passage, &)
        own_candidates(passage, &)
        addresses(passage, &)
        passage.each_match(FileAddress::PATTERN) do |from, to|
          path = FileAddress.path(passage.part(from, to), local_host: @local_host)
          yield (:path if path), path, from, to
        end
        traces(passage, &)
        quoted_paths(passage, &)
        passage.each_match(ADDRESS) { |from, to| yield :path, nil, from, to }
        remotes(passage, &)
        passage.each_match(IMAGE) { |from, to| yield :path, passage.part(from, to), from, to }
        passage.each_match(NO_PATH) { |from, to| yield :path, nil, from, to }
        pages(passage, &)
        computers(passage, &)
        passage.each_match(TAG) { |from, to| yield nil, nil, from, to }
        paths(passage, &)
        hashes(passage, &)
      end

      # The text of one that leads to another computer can still be a path.
      def hyperlinks(passage)
        passage.each_link do |from, to, link|
          next yield :link, link, from, to if link.match?(LinkFinder::SAFE)

          path = FileAddress.path_of_link(link, local_host: @local_host)
          yield :path, path, from, to if path
        end
      end

      def own_candidates(passage)
        @patterns.select! do |pattern, limited|
          passage.each_match(limited, limit: PATTERN_LIMIT) do |from, to|
            yield :pattern, passage.part(from, to), from, to, pattern
          end
          true
        rescue Regexp::TimeoutError, EncodingError
          false # It would be as slow with the next line.
        end
      end

      def addresses(passage)
        LinkFinder.each_address(passage.text, start: LinkFinder::ANY_START) do |text, from|
          yield text.match?(LinkFinder::SAFE) ? :link : :path, text, from, from + text.bytesize
        end
      end

      def traces(passage)
        passage.each_match(TRACE) do |from, to|
          before, path, line = passage.part(from, to).split(/"(?:, lines? )?/)
          from += before.bytesize + 1
          yield :path, "#{path}:#{line}", from, from + path.bytesize
        end
        passage.each_match(CONTEXT) do |from, to|
          text = path(passage.part(from, to).sub(/-(\d+)-\z/, ':\1'), file: true)
          yield :path, text, from, to if text
        end
      end

      # Without a blank in them, they are found as all the others.
      def quoted_paths(passage)
        passage.each_match(QUOTED) do |from, to|
          quote, path = passage.part(from, to).match(QUOTED).values_at(:quote, :path)
          next if !path.include?(" ") || path.match?(COMMAND)

          from += quote.bytesize
          yield :path, path, from, from + path.bytesize if !path.match?(BLANK_IN_NAME) || path.match?(EXTENSION)
        end
      end

      def remotes(passage)
        passage.each_match(REMOTE) do |from, to|
          text = without_dots(passage.part(from, to))
          path = text[/:(.*)/, 1]
          yield :path, text, from, from + text.bytesize if path.match?(%r{/|\.git\z}) && !path.include?("//")
        end
      end

      def pages(passage)
        passage.each_match(PAGE) do |from, to|
          text = passage.part(from, to).sub(PAGE_END, "")
          yield :path, text, from, from + text.bytesize
        end
      end

      # An address of version 6 can have one of version 4 in it.
      def computers(passage)
        passage.each_match(IPV6) do |from, to|
          text = passage.part(from, to).sub(IPV6_END, "")
          yield :ip, text, from, from + text.bytesize if ipv6?(text)
        end
        passage.each_match(IP) { |from, to| yield :ip, passage.part(from, to), from, to }
      end

      # Eight groups of digits, or fewer with a "::". Names in programs have "::"
      # too, but seldom a digit.
      def ipv6?(text)
        address = text[/[\h:.]+/]
        # In brackets, with a port after them, it cannot be a name.
        return false if address.length > IPV6_LENGTH || !(address.match?(/\d/) || text.start_with?("["))

        # The last two groups can be written as an address of version 4.
        first, last, more = address.sub(/(?<=:)#{IPV4}\z/o, "0:0").split("::", -1)
        groups = [first, *last].flat_map { |part| part.split(":", -1) }
        groups.all?(/\A\h{1,4}\z/) && more.nil? && (last ? groups.size < 8 : groups.size == 8)
      end

      def paths(passage)
        diff = passage.text.match?(DIFF)
        passage.each_match(PATH) do |from, to|
          next yield nil, nil, from, to if rest?(passage, from, to)

          text = passage.part(from, to)
          prefix = text.slice!(DIFF_PREFIX) if diff
          from += (prefix || text.slice!(OPTION)).to_s.bytesize
          renamed = text.gsub!(NEW_NAME) { Regexp.last_match(1) }
          text << place(text, passage, from, to)
          text = path(text, file: prefix || renamed || file?(text, passage, to) || dotfile?(text, passage, from))
          yield :path, text, from, to if text
        end
      end

      # The place that a message has after a name, as ":12" or ":12:5".
      def place(name, passage, from, to)
        return "" if name.match?(/:|\.\z/)

        after = passage.part(to, to + AFTER_NAME).scrub
        form, known = MESSAGES.find { |form, _| after.match?(form) }
        return "" unless form && "#{before(passage, from)[LAST_WORD]}#{name}".match?(known)

        ":#{after.match(form).captures.compact.join(":")}"
      end

      def before(passage, from) = passage.part([from - BEFORE_NAME, 0].max, from).scrub

      def dotfile?(name, passage, from)
        name.match?(DOTFILE) && before(passage, from).match?(BEFORE_DOTFILE)
      end

      def hashes(passage)
        diff = passage.text.start_with?("index ")
        passage.each_match(HASHES) do |from, to|
          text = passage.part(from, to)
          hashes = text.scan(HASH)
          # One without a letter, or without a digit, is seldom a hash.
          next unless (diff && hashes.size > 1) || hashes.any? { |hash| hash.match?(/\d/) && hash.match?(/[a-f]/) }

          text.scan(HASH) do |hash|
            first, last = Regexp.last_match.offset(0)
            yield :hash, hash, from + first, from + last unless hash.match?(NULL_ID)
          end
        end
      end

      # Whether what follows a name shows that it is the one of a file.
      def file?(name, passage, to)
        after = passage.part(to, to + AFTER_NAME).scrub
        after.match?(COMPILED) ? name.match?(FILE_NAME) : after.match?(TESTED) && name.end_with?(".py")
      end

      # Whether a match is only the end of a path. Three stars and a character before
      # or after them have up to 8 bytes.
      def rest?(passage, from, to)
        return true if passage.part(from, from + SHORTENED.bytesize) == SHORTENED
        return false unless passage.part(from, from + 1) == "/"

        before = before(passage, from)
        return false unless before.match?(REST)

        stars = before[STARS]
        stars.nil? || !passage.part(to, to + 8).scrub.match?(/\A#{Regexp.escape(stars)}#{AFTER_STARS}/)
      end

      # A word is a path when it has a slash, or the number of a line, or when it is
      # known to be a +file+.
      def path(text, file:)
        name, place = text.match(/\A([^:]+)(:.*)?\z/)&.captures
        return unless name

        name = without_dots(name) unless place
        return if (name.include?("//") && !name.match?(ROOT)) || !name.match?(%r{\p{L}|\A[.~]+/})

        "#{name}#{place}" if file || name.include?("/") || (place && name.match?(FILE_NAME))
      end

      # The end of a sentence does not belong to a path, but "/a/.." does.
      def without_dots(path) = path.sub(%r{(?<=[^./])\.+\z}, "")
    end
  end
end
