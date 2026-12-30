# frozen_string_literal: true

require "open3"

module Obentou
  module Font
    # Finds font files. Linux and BSD have fontconfig for that; macOS, and
    # systems without fontconfig, are searched directly.
    class Locator
      DEFAULT_FAMILIES = { macos: "Menlo", linux: "monospace", bsd: "monospace" }.freeze
      DIRECTORIES = {
        macos: %w[~/Library/Fonts /Library/Fonts /System/Library/Fonts /System/Library/Fonts/Supplemental],
        linux: %w[~/.local/share/fonts ~/.fonts /usr/local/share/fonts /usr/share/fonts],
        bsd: %w[~/.local/share/fonts ~/.fonts /usr/local/share/fonts /usr/X11R6/lib/X11/fonts /usr/pkg/share/fonts
                /usr/X11R7/lib/X11/fonts]
      }.freeze
      # What fontconfig would find for a name that stands for any font of a kind.
      GENERIC_FAMILIES = {
        "monospace" => ["Menlo", "DejaVu Sans Mono", "Liberation Mono", "Noto Sans Mono", "Ubuntu Mono", "FreeMono"]
      }.freeze
      # Styles that are only taken for a missing character when no plain font has it.
      STYLED_FILE = /bold|italic|oblique/i
      FONTCONFIG_FORMAT = '%{file}\n%{index}\n%{family}\n' # rubocop:disable Style/FormatStringToken
      # Names that stand for a kind of font: whatever fontconfig finds for them is right.
      GENERIC_NAMES = %w[monospace mono sansserif sans serif cursive fantasy fangsong math emoji systemui uimonospace
                         uisansserif uiserif uirounded].freeze
      # Fontconfig answers this name with the font that it takes for every unknown one.
      UNKNOWN_FAMILY = "obentou no such font"
      EXTENSIONS = %w[ttf otf ttc otc].freeze
      EMOJI_FAMILIES = { macos: "Apple Color Emoji", linux: "Noto Color Emoji", bsd: "Noto Color Emoji" }.freeze
      GRINNING_FACE = 0x1F600
      # Fonts that together cover most characters, by the start of the file name.
      MACOS_FALLBACKS = ["Menlo", "ヒラギノ角ゴシック W3", "Hiragino Sans GB", "AppleSDGothicNeo", "Apple Symbols",
                         "Apple Braille", "STIXTwoMath", "Arial Unicode", "NotoSansSymbols",
                         # Myanmar, Khmer, Sinhala, Ethiopic, Inuktitut, Cherokee, and Yi with Mongolian.
                         "NotoSansMyanmar", "Khmer Sangam MN", "Sinhala Sangam MN", "Kefa", "EuphemiaCAS", "Geneva",
                         "STHeiti Light"].freeze
      # Fonts for single letters and signs that the others do not have, such as
      # one of Bengali and the bitcoin.
      MACOS_LAST_FALLBACKS = ["Kohinoor", "KohinoorBangla", "KohinoorTelugu", "KohinoorGujarati", "NotoSansOriya",
                              "NotoSansKannada", "Malayalam MN", "Tamil Sangam MN", "InaiMathi", "MuktaMahee",
                              "Kailasa", "NotoSansArmenian", "ArialHB", "GeezaPro", "SFArabic", "Helvetica",
                              "NewYork", "SFNS", "CJKSymbolsFallback"].freeze
      # macOS has one of these for every other script.
      RARE_SCRIPTS = /\ANoto(?:Sans|Serif)[^-]*-Regular\./
      # The names of the usual weights, the best one first. Plain italics have none.
      REGULAR_WEIGHTS = ["", "regular", "book", "roman", "normal", "medium"].freeze
      BOLD_WEIGHTS = %w[bold].freeze
      SLANT = /[\s_-]*(?:italic|oblique)\z/
      # What has a meaning in a fontconfig pattern. The comma is left out: it
      # separates the families of a list, such as "JetBrains Mono, monospace".
      PATTERN_SYNTAX = /[-:\\]/

      def initialize(platform: Platform.current)
        @platform = platform
      end

      def default_family = DEFAULT_FAMILIES.fetch(@platform)

      # Returns the sources for [regular, bold, italic, bold italic]. All but
      # the first are nil when the family does not have them.
      def family(name)
        sources = fontconfig? ? match_family(name) : scan_families(name)
        sources[0] or raise NotFound, "font not found: #{name}"
        sources
      end

      def emoji
        name = EMOJI_FAMILIES.fetch(@platform)
        return scan_family(name)[0] unless fontconfig?

        source = match("#{name}:lang=und-zsye")
        source if source && draws_emoji?(source)
      end

      # Fonts to try, in this order, when the main font lacks a character.
      def fallbacks
        @fallbacks ||= @platform == :macos ? macos_fallbacks : fontconfig_fallbacks
      end

      private

      def fontconfig?
        return @fontconfig unless @fontconfig.nil?

        @fontconfig = @platform != :macos && !match("monospace").nil?
      end

      # Without an emoji font, fontconfig gives any other one.
      def draws_emoji?(source)
        Face.with(source) { |face| return face.covers?(GRINNING_FACE) }
      end

      def match(pattern) = fontconfig(pattern).first

      # Runs fc-match, which starts a process: not something to do per character.
      def fontconfig(*)
        output, status = Open3.capture2("fc-match", "-f", FONTCONFIG_FORMAT, *, err: File::NULL)
        return [] unless status.success?

        sources = output.lines(chomp: true).each_slice(3).map do |path, index, families|
          Source.new(path:, index: index.to_i).tap { |source| (@families ||= {})[source] = families }
        end
        sources.select { |source| File.file?(source.path) }
      rescue SystemCallError
        [] # fontconfig is not installed.
      end

      # The names that fontconfig told for the family of a font, in every language, with commas between them.
      def families_of(source) = @families&.fetch(source, nil).to_s

      # Instead of a missing style, fontconfig gives the closest one that is there.
      def match_family(names)
        pattern = names.gsub(PATTERN_SYNTAX) { |char| "\\#{char}" }
        regular = match("#{pattern}:regular")
        return [] if regular.nil? || substitute?(regular, names)

        styles = %w[bold italic bold:italic].map { |style| match("#{pattern}:#{style}") }
        bold, italic, both = styles.map { |source| source unless source == regular }
        # Equal to both, it is the only styled face, and so really bold italic.
        both = nil if (both == bold) ^ (both == italic)
        [regular, bold, italic, both]
      end

      # Instead of a missing family, fontconfig gives its default font. Another
      # font with another name is an alias, such as Liberation Mono for Courier New.
      def substitute?(source, names)
        known, asked = [families_of(source), names].map { |list| normalize(list).split(",") }
        return false if asked.intersect?(GENERIC_NAMES + known)

        source == match("#{UNKNOWN_FAMILY}:regular")
      end

      # Takes a list of families too, as fontconfig does.
      def scan_families(names)
        names = names.split(",").flat_map { |name| GENERIC_FAMILIES.fetch(normalize(name), [name]) }
        names.lazy.map { |name| scan_family(name) }.find(&:any?) || []
      end

      def scan_family(name)
        wanted = normalize(name)
        return [] if wanted.empty?

        near, others = font_files.partition { |path| normalize(File.basename(path)).start_with?(wanted) }
        [near, others].each do |files|
          found = files.flat_map { |path| faces_of(path, wanted) }
          return replace_missing_regular(*choose_styles(found)) if found.any?
        end
        []
      end

      Candidate = Data.define(:source, :bold, :italic, :style)
      private_constant :Candidate

      def faces_of(path, wanted)
        found = []
        Face.each_in(path) do |face|
          next unless normalize(face.family) == wanted

          found << candidate(face)
          face.instances.each { |source| Face.with(source) { |instance| found << candidate(instance) } }
        end
        found
      end

      # A style of a variable font has only a name: the flags are those of the whole font.
      def candidate(face)
        style = face.style_name.downcase
        Candidate.new(source: face.source, bold: face.bold? || BOLD_WEIGHTS.include?(style.sub(SLANT, "")),
                      italic: face.italic? || style.match?(SLANT), style:)
      end

      def choose_styles(candidates)
        [[false, false], [true, false], [false, true], [true, true]].map do |bold, italic|
          matching = candidates.select { |candidate| candidate.bold == bold && candidate.italic == italic }
          weights = bold ? BOLD_WEIGHTS : REGULAR_WEIGHTS
          matching.min_by { |candidate| weights.index(candidate.style.sub(SLANT, "")) || weights.size }&.source
        end
      end

      # Some families have only a bold face, for example. A face stays listed with
      # its own style, so that nothing imitates what it has already.
      def replace_missing_regular(regular, bold, italic, both)
        closest = regular || bold || italic
        closest ? [closest, bold, italic, both] : [both] * 4
      end

      def font_files
        @font_files ||= DIRECTORIES.fetch(@platform).flat_map do |directory|
          files_below(File.expand_path(directory)).select do |path|
            EXTENSIONS.include?(File.extname(path).scrub.downcase.delete_prefix("."))
          end
        end
      end

      # The directory is no part of the pattern, as its name can have characters
      # with a meaning there. Joined as bytes: encodings can differ.
      def files_below(directory)
        Dir.glob("**/*.*", base: directory).map do |file|
          File.join(directory.b, file.b).force_encoding(file.encoding)
        end
      end

      # Without fontconfig, nothing tells which fonts have many characters.
      def fontconfig_fallbacks
        sources = fontconfig("-s", "monospace")
        return sources if sources.any?

        plain, styled = font_files.partition { |path| !File.basename(path).scrub.match?(STYLED_FILE) }
        (plain + styled).map { |path| Source.new(path:, index: 0) }
      end

      def macos_fallbacks
        first, last = [MACOS_FALLBACKS, MACOS_LAST_FALLBACKS].map do |names|
          names.filter_map { |name| file_of(name) }
        end
        rare = font_files.select { |file| File.basename(file).scrub.match?(RARE_SCRIPTS) }
        (first | rare | last).map { |path| Source.new(path:, index: 0) }
      end

      def file_of(name)
        wanted = normalize(name)
        font_files.select { |file| normalize(File.basename(file)).start_with?(wanted) }.min_by(&:length)
      end

      # File names can have any bytes, and the encoding of the locale.
      def normalize(name)
        String.new(name, encoding: Encoding::UTF_8).scrub.unicode_normalize(:nfc).downcase.delete(" _-")
      end
    end
  end
end
