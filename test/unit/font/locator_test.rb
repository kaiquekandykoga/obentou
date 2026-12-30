# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class LocatorTest < Test::Unit::TestCase
  # Knows its files without looking at the disk.
  class FakeLocator < Obentou::Font::Locator
    def initialize(*files)
      super(platform: :macos)
      @font_files = files
    end
  end

  test "does not confuse the weights of a fallback font" do
    locator = FakeLocator.new("/f/ヒラギノ角ゴシック W0.ttc".unicode_normalize(:nfd),
                              "/f/ヒラギノ角ゴシック W3.ttc".unicode_normalize(:nfd))
    assert_equal(["W3.ttc"], locator.fallbacks.map { |source| source.path[-6..] })
  end

  # Answers like fontconfig and counts the questions, since each is a process.
  class FakeFontconfig < Obentou::Font::Locator
    attr_reader :calls

    def fontconfig(*arguments)
      @calls = @calls.to_i + 1
      arguments.include?("-s") ? [Obentou::Font::Source.new(path: "/f/a.ttf", index: 0)] : []
    end
  end

  test "asks fontconfig only once for the fallback fonts" do
    locator = FakeFontconfig.new(platform: :linux)
    fallbacks = Array.new(3) { locator.fallbacks }
    assert_equal([["/f/a.ttf"]] * 3, fallbacks.map { |sources| sources.map(&:path) })
    assert_equal 1, locator.calls
  end

  test "prefers the plain file of a fallback font" do
    locator = FakeLocator.new("/f/Apple Braille Outline 6 Dot.ttf", "/f/Apple Braille.ttf")
    assert_equal(["/f/Apple Braille.ttf"], locator.fallbacks.map(&:path))
  end

  test "has the fonts of rare scripts too, but last" do
    files = ["/f/NotoSansBamum-Regular.ttf", "/f/NotoSerifBalinese-Regular.ttf", "/f/NotoSans-Black.ttf",
             "/f/NotoSansSymbols-Regular.ttf", "/f/Kefa.ttc", "/f/Geneva.ttf", "/f/Menlo.ttc"]
    names = FakeLocator.new(*files).fallbacks.map { |source| File.basename(source.path) }
    assert_equal ["Menlo.ttc", "NotoSansSymbols-Regular.ttf", "Kefa.ttc", "Geneva.ttf", "NotoSansBamum-Regular.ttf",
                  "NotoSerifBalinese-Regular.ttf"], names
  end

  # Has one family, with a file for every style.
  class FakeStyles < Obentou::Font::Locator
    def initialize(*styles)
      super(platform: :macos)
      @font_files = styles.map { |style| "/f/Demo-#{style.delete(" ")}.ttf" }.sort
      @styles = styles.to_h { |style| ["/f/Demo-#{style.delete(" ")}.ttf", style] }
    end

    def names = family("Demo").map { |source| source && @styles[source.path] }

    def faces_of(path, _wanted)
      style = @styles.fetch(path)
      [Candidate.new(source: Obentou::Font::Source.new(path:, index: 0), bold: style.match?(/\b(Bold|Black)\b/),
                     italic: style.match?(/Italic|Oblique/), style: style.downcase)]
    end
  end

  data(
    "medium before regular" => [%w[Medium Regular], ["Regular", nil, nil, nil]],
    "book before medium" => [%w[Book ExtraLight Medium], ["Book", nil, nil, nil]],
    "medium before others" => [%w[Light Medium], ["Medium", nil, nil, nil]],
    "first of the others" => [%w[Light Thin], ["Light", nil, nil, nil]],
    "light italics" => [["Regular", "ExtraBold Italic", "ExtraLight Italic", "Light Italic", "Medium Italic", "Italic"],
                        ["Regular", nil, "Italic", nil]],
    "oblique" => [["Regular", "Light Oblique", "Oblique"], ["Regular", nil, "Oblique", nil]],
    "book italic" => [["Book", "Black", "Extra Italic", "Book Italic"], ["Book", "Black", "Book Italic", nil]],
    "medium italic" => [["Regular", "Light Italic", "Medium Italic"], ["Regular", nil, "Medium Italic", nil]],
    "bold" => [["Regular", "Black", "Bold", "Black Italic", "Bold Italic"], ["Regular", "Bold", nil, "Bold Italic"]],
    "bold oblique" => [["Regular", "Black Oblique", "Bold Oblique"], ["Regular", nil, nil, "Bold Oblique"]]
  )
  test "chooses the usual weight of each style" do |(styles, expected)|
    assert_equal expected, FakeStyles.new(*styles).names
  end

  data(
    "bold only" => [%w[Bold], ["Bold", "Bold", nil, nil]],
    "italic only" => [%w[Italic], ["Italic", nil, "Italic", nil]],
    "bold and italic" => [["Bold", "Bold Italic", "Italic"], ["Bold", "Bold", "Italic", "Bold Italic"]],
    "no upright face" => [["Bold Italic", "Italic"], ["Italic", nil, "Italic", "Bold Italic"]],
    "bold italic only" => [["Bold Italic"], ["Bold Italic"] * 4]
  )
  test "takes the closest face when a family has no regular one" do |(styles, expected)|
    assert_equal expected, FakeStyles.new(*styles).names
  end

  # Knows the family of every file.
  class FakeFamilies < FakeLocator
    def initialize(files)
      super(*files.keys)
      @families = files
    end

    def faces_of(path, wanted)
      return [] unless normalize(@families.fetch(path)) == wanted

      [Candidate.new(source: Obentou::Font::Source.new(path:, index: 0), bold: false, italic: false, style: "")]
    end
  end

  data("first" => ["Menlo, Monaco", "/f/Menlo.ttc"], "second" => ["JetBrains Mono, Menlo", "/f/Menlo.ttc"],
       "empty names" => [", ,Monaco,", "/f/Monaco.ttf"], "other file name" => ["No Font,Odd One", "/f/x.ttf"])
  test "takes the first family of a list that exists" do |(list, expected)|
    locator = FakeFamilies.new("/f/Menlo.ttc" => "Menlo", "/f/Monaco.ttf" => "Monaco", "/f/x.ttf" => "Odd One")
    assert_equal expected, locator.family(list).first.path
  end

  data("macOS" => [:macos, "Menlo"], "Linux" => [:linux, "Liberation Mono"], "BSD" => [:bsd, "DejaVu Sans Mono"])
  test "finds a font for monospace without fontconfig" do |(platform, family)|
    locator = FakeFamilies.new("/f/a.ttf" => "Odd One", "/f/#{family}.ttf" => family)
    locator.instance_variable_set(:@platform, platform)
    locator.define_singleton_method(:fontconfig) { |*| [] }
    paths = ["monospace", "No Font, Monospace"].map { |name| locator.family(name).first.path }
    assert_equal ["/f/#{family}.ttf"], paths.uniq
  end

  test "has fallback fonts without fontconfig, the plain ones first" do
    locator = FakeLocator.new("/f/Some-Bold.ttf", "/f/Some-Italic.ttf", "/f/Some-Regular.ttf", "/f/CJK.ttc")
    locator.instance_variable_set(:@platform, :linux)
    locator.define_singleton_method(:fontconfig) { |*| [] }
    assert_equal(%w[Some-Regular.ttf CJK.ttc Some-Bold.ttf Some-Italic.ttf],
                 locator.fallbacks.map { |source| File.basename(source.path) })
  end

  data("list" => "No Font, Odd One", "nothing" => "", "comma" => ",")
  test "names all families of a list when none exists" do |list|
    error = assert_raise(Obentou::Font::NotFound) { FakeFamilies.new("/f/Menlo.ttc" => "Menlo").family(list) }
    assert_equal "font not found: #{list}", error.message
  end

  data("binary name" => "/f/\xFF\xFE.ttf", "other encoding" => "/f/caf\xE9.ttf".dup.force_encoding("US-ASCII"))
  test "a file name that is not valid does not stop the search" do |broken|
    locator = FakeFamilies.new(broken => "Broken", "/f/Menlo.ttc" => "Menlo", "/f/x.ttf" => "日本")
    assert_equal(["/f/Menlo.ttc", "/f/x.ttf"], %w[Menlo 日本].map { |name| locator.family(name).first.path })
    assert_equal(["/f/Menlo.ttc"], locator.fallbacks.map(&:path))
  end

  test "finds files whatever the case of their extension" do
    home = Dir.home
    Dir.mktmpdir do |directory|
      ENV["HOME"] = directory
      fonts = File.join(directory, "Library/Fonts/Sub")
      FileUtils.mkdir_p(fonts)
      %w[a.ttf b.TTF c.Otf d.TTC e.txt f].each { |name| File.write(File.join(fonts, name), "") }
      found = Obentou::Font::Locator.new(platform: :macos).send(:font_files).grep(/\A#{Regexp.escape(directory)}/)
      assert_equal %w[a.ttf b.TTF c.Otf d.TTC], found.map { |path| File.basename(path) }.sort
    end
  ensure
    ENV["HOME"] = home
  end

  def files_below(directory)
    Obentou::Font::Locator.new(platform: :macos).send(:files_below, directory)
  end

  data("brackets" => "ho[m]e", "braces" => "{a,b}", "star" => "a*", "question mark" => "a?", "backslash" => "a\\b",
       "open bracket" => "a[", "open brace" => "a{", "ordinary" => "home")
  test "finds the fonts of a home directory whatever its name" do |name|
    home = Dir.home
    Dir.mktmpdir do |directory|
      ENV["HOME"] = File.join(directory, name)
      fonts = File.join(directory, name, "Library/Fonts")
      FileUtils.mkdir_p(File.join(fonts, "Sub"))
      expected = %w[Sub/b.otf a.ttf].map { |file| File.join(fonts, file) }
      expected.each { |path| File.write(path, "") }
      found = Obentou::Font::Locator.new(platform: :macos).send(:font_files)
      assert_equal expected, found.select { |path| path.start_with?(directory) }.sort
    end
  ensure
    ENV["HOME"] = home
  end

  test "finds the fonts of a directory that is a symbolic link, but not those behind a link inside it" do
    Dir.mktmpdir do |directory|
      %w[real other].each { |name| FileUtils.mkdir_p(File.join(directory, name)) }
      %w[real/a.ttf other/b.ttf].each { |name| File.write(File.join(directory, name), "") }
      File.symlink(File.join(directory, "other"), File.join(directory, "real/inner"))
      File.symlink(File.join(directory, "real"), File.join(directory, "link"))
      assert_equal [File.join(directory, "link/a.ttf")], files_below(File.join(directory, "link"))
    end
  end

  # With the locale C, the name of the directory is not valid in its own encoding.
  test "joins names with different encodings" do
    Dir.mktmpdir do |directory|
      fonts = File.join(directory, "café")
      FileUtils.mkdir_p(fonts)
      File.write(File.join(fonts, "日本.ttf"), "")
      found = files_below(fonts.dup.force_encoding(Encoding::US_ASCII))
      assert_equal([File.join(fonts, "日本.ttf").b], found.map(&:b))
    end
  end

  test "finds nothing in a directory that is missing" do
    assert_equal [], files_below("/no/such/directory")
  end

  # Answers like fontconfig for one family: with the closest style it has.
  class FakeStylesOfFontconfig < Obentou::Font::Locator
    def initialize(answers)
      super(platform: :linux)
      @answers = answers
    end

    def fontconfig(pattern)
      name = @answers.fetch(pattern.delete_prefix("Demo:"), "other")
      [Obentou::Font::Source.new(path: name, index: 0)]
    end
  end

  data(
    "all" => [%w[r b i bi], %w[r b i bi]], "regular only" => [%w[r r r r], ["r", nil, nil, nil]],
    "no italics" => [%w[r b r b], ["r", "b", nil, nil]], "no bold" => [%w[r r i i], ["r", nil, "i", nil]],
    "no bold italic" => [%w[r b i b], ["r", "b", "i", nil]], "only bold italic" => [%w[r x x x], %w[r x x x]]
  )
  test "a style that fontconfig replaces by another one is missing" do |(answers, expected)|
    locator = FakeStylesOfFontconfig.new(%w[regular bold italic bold:italic].zip(answers).to_h)
    assert_equal(expected, locator.family("Demo").map { |source| source&.path })
  end

  # Answers like fontconfig and records the patterns.
  class RecordingFontconfig < Obentou::Font::Locator
    attr_reader :patterns

    def fontconfig(*arguments)
      (@patterns ||= []).concat(arguments)
      [Obentou::Font::Source.new(path: "/f/a.ttf", index: 0)]
    end

    def draws_emoji?(_source) = true
    def families_of(_source) = "Semi-Bold: a b\\c"
  end

  test "escapes what has a meaning in a fontconfig pattern" do
    locator = RecordingFontconfig.new(platform: :linux)
    locator.family("Semi-Bold: a b\\c")
    name = "Semi\\-Bold\\: a b\\\\c"
    assert_equal ["#{name}:regular", "#{name}:bold", "#{name}:italic", "#{name}:bold:italic"], locator.patterns.last(4)
  end

  test "keeps the comma between the families of a list" do
    locator = RecordingFontconfig.new(platform: :linux)
    locator.family("Semi-Bold, monospace")
    assert_equal "Semi\\-Bold, monospace:regular", locator.patterns[-4]
  end

  test "does not escape the language of the emoji font" do
    locator = RecordingFontconfig.new(platform: :linux)
    locator.emoji
    assert_equal "Noto Color Emoji:lang=und-zsye", locator.patterns.last
  end

  # Answers every name, as fontconfig does: with the default font when nobody has the name.
  class FakeSubstitutes < Obentou::Font::Locator
    FAMILIES = { "sans.ttf" => ["Demo Sans"], "mono.ttf" => ["Demo Mono"], "nimbus.ttf" => ["Nimbus Sans"],
                 "zen.ttc" => ["Zen Hei", "正黑"] }.freeze
    ALIASES = { "monospace" => "mono.ttf", "helvetica" => "nimbus.ttf" }.freeze

    attr_reader :calls

    def initialize = super(platform: :linux)

    def fontconfig(pattern)
      @calls = @calls.to_i + 1
      files = pattern.sub(/:.*/, "").split(",").filter_map { |name| file_of(name.strip.downcase) }
      [Obentou::Font::Source.new(path: files.first || "sans.ttf", index: 0)]
    end

    def file_of(name)
      ALIASES[name] || FAMILIES.find { |_, names| names.any? { |other| other.downcase == name } }&.first
    end

    # The output of a program has the encoding of the locale.
    def families_of(source) = FAMILIES.fetch(source.path).join(",").force_encoding(Encoding::US_ASCII)
  end

  data("name" => "No Font", "list" => "No Font, Odd One", "nothing" => "", "comma" => ",")
  test "does not take the substitute of fontconfig for a font that is not installed" do |name|
    error = assert_raise(Obentou::Font::NotFound) { FakeSubstitutes.new.family(name) }
    assert_equal "font not found: #{name}", error.message
  end

  data("name" => ["Demo Mono", "mono.ttf"], "other case" => ["demo MONO", "mono.ttf"],
       "default font" => ["Demo Sans", "sans.ttf"], "localized" => ["正黑", "zen.ttc"],
       "list" => ["No Font, Demo Mono", "mono.ttf"], "default font in a list" => ["No Font,Demo Sans", "sans.ttf"],
       "alias" => ["Helvetica", "nimbus.ttf"], "alias in a list" => ["No Font, Helvetica", "nimbus.ttf"],
       "monospace" => ["monospace", "mono.ttf"], "sans-serif" => ["sans-serif", "sans.ttf"],
       "sans" => ["Sans", "sans.ttf"], "system-ui" => ["system-ui", "sans.ttf"],
       "generic in a list" => ["No Font, sans-serif", "sans.ttf"])
  test "takes what fontconfig finds for a name that it knows" do |(name, file)|
    assert_equal file, FakeSubstitutes.new.family(name).first.path
  end

  data("own name" => ["Demo Mono", 0], "generic name" => ["monospace", 0], "alias" => ["Helvetica", 1])
  test "asks fontconfig about substitutes only when the family has another name" do |(name, more)|
    locator = FakeSubstitutes.new
    locator.family(name)
    assert_equal 5 + more, locator.calls # One for each style, and one to see that fontconfig is there.
  end
end
