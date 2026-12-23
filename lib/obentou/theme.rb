# frozen_string_literal: true

module Obentou
  # A named set of colors. +ansi+ holds the first 16 palette entries.
  Theme = Data.define(:foreground, :background, :cursor, :selection, :ansi)

  class Theme
    BUILT_IN = {
      obentou: new(
        foreground: 0xe8e3d9, background: 0x1b1a1f, cursor: 0xf2a65a, selection: 0x4a4458,
        ansi: [0x2b2930, 0xe5686b, 0x8fb573, 0xe8c26a, 0x6f9fd8, 0xb98bd0, 0x6cb8b0, 0xd6d0c4,
               0x5f5b69, 0xf58a8c, 0xacd08f, 0xf5d88f, 0x93bcec, 0xd2aae6, 0x90d4cc, 0xfaf6ee].freeze
      ),
      light: new(
        foreground: 0x24222b, background: 0xffffff, cursor: 0xc45a10, selection: 0xd8d3ea,
        ansi: [0x24222b, 0xb42b32, 0x3f7323, 0x875d00, 0x2459a6, 0x7c3d9a, 0x12706a, 0xd0ced6,
               0x67636f, 0xcf3a42, 0x4b8128, 0x976a00, 0x3270c2, 0x9650b6, 0x1b7f78, 0xecebf0].freeze
      ),
      solarized_dark: new(
        foreground: 0x839496, background: 0x002b36, cursor: 0x93a1a1, selection: 0x0f4b58,
        ansi: [0x073642, 0xdc322f, 0x859900, 0xb58900, 0x268bd2, 0xd33682, 0x2aa198, 0xeee8d5,
               0x002b36, 0xcb4b16, 0x586e75, 0x657b83, 0x839496, 0x6c71c4, 0x93a1a1, 0xfdf6e3].freeze
      ),
      gruvbox: new(
        foreground: 0xebdbb2, background: 0x282828, cursor: 0xebdbb2, selection: 0x504945,
        ansi: [0x282828, 0xcc241d, 0x98971a, 0xd79921, 0x458588, 0xb16286, 0x689d6a, 0xa89984,
               0x928374, 0xfb4934, 0xb8bb26, 0xfabd2f, 0x83a598, 0xd3869b, 0x8ec07c, 0xebdbb2].freeze
      )
    }.freeze

    # Weights of red, green and blue: how bright each of them looks.
    LUMINANCE = [0.2126, 0.7152, 0.0722].freeze
    private_constant :LUMINANCE

    # Whether light text belongs on the background.
    def dark?
      parts = [16, 8, 0].map { |shift| (background >> shift) & 0xFF }
      parts.zip(LUMINANCE).sum { |part, weight| part * weight } < 0x80
    end

    def self.names = BUILT_IN.keys
    def self.default = fetch(:light)

    def self.fetch(name)
      _, theme = BUILT_IN.find { |known, _| known.to_s == name.to_s }
      theme or raise ArgumentError, "unknown theme: #{name || name.inspect} (known: #{names.join(", ")})"
    end
  end
end
