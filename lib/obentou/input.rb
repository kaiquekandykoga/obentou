# frozen_string_literal: true

module Obentou
  # Turns keys and mouse movements into what programs and people expect.
  module Input
  end
end

require_relative "input/key_press"
require_relative "input/system_shortcuts"
require_relative "input/kitty_keys"
require_relative "input/modified_keys"
require_relative "input/key_encoder"
require_relative "input/mouse_encoder"
require_relative "input/pane"
require_relative "input/panes"
require_relative "input/selection"
require_relative "input/link_finder"
require_relative "input/file_address"
require_relative "input/passage"
require_relative "input/search"
require_relative "input/hints"
require_relative "input/plain_text"
require_relative "input/fuzzy"
require_relative "input/dialog"
require_relative "input/text_dialog"
require_relative "input/list_dialog"
require_relative "input/command_palette"
require_relative "input/search_dialog"
require_relative "input/hint_dialog"
require_relative "input/question"
require_relative "input/command_marks"
require_relative "input/prompt_click"
require_relative "input/pointer"
require_relative "input/controller"
