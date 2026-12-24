# frozen_string_literal: true

module Obentou
  # How a cell looks. Styles are immutable and shared between cells, so equal
  # neighbours can usually be recognised by identity.
  Style = Data.define(:fg, :bg, :flags, :underline, :underline_color, :link)

  class Style
    BOLD = 1
    FAINT = 2
    ITALIC = 4
    BLINK = 8
    INVERSE = 16
    HIDDEN = 32
    STRIKE = 64
    OVERLINE = 128
    # The cell belongs to a prompt among typed text. This does not show, and it
    # is no attribute that a program can change.
    PROMPT = 256

    DEFAULT = new(fg: nil, bg: nil, flags: 0, underline: 0, underline_color: nil, link: nil)

    { bold: BOLD, faint: FAINT, italic: ITALIC, blink: BLINK, inverse: INVERSE,
      hidden: HIDDEN, strike: STRIKE, overline: OVERLINE, prompt: PROMPT }.each do |name, flag|
      define_method(:"#{name}?") { flags.anybits?(flag) }
    end

    def in_prompt(enabled)
      style = with(flags: enabled ? flags | PROMPT : flags & ~PROMPT)
      style == DEFAULT ? DEFAULT : style
    end

    # The style of a cell erased while this style is active.
    def erased = bg ? DEFAULT.with(bg:) : DEFAULT

    # True when a blank cell in this style still shows something.
    def decorated? = underline.positive? || flags.anybits?(STRIKE | OVERLINE) || !link.nil?
  end
end
