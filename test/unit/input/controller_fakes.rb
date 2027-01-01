# frozen_string_literal: true

# Stand in for the application, which needs a display.
module ControllerFakes
  class FakeApi
    attr_reader :calls

    def initialize = @calls = []
    def paste(text = nil) = @calls << (text ? [:paste, text] : :paste)
    def paste_path(path) = @calls << [:paste_path, path]
    def copy(text = nil) = @calls << (text ? [:copy, text] : :copy)
    def open_link(link) = @calls << link
  end

  class FakeApp
    attr_reader :terminal, :config, :api, :sent, :bound
    attr_accessor :clipboard, :system_shortcuts

    def initialize(terminal, config)
      @terminal = terminal
      @config = config
      @api = FakeApi.new
      @sent = +""
      @bound = []
      @clipboard = "from the clipboard"
      @system_shortcuts = []
    end

    def send_bytes(bytes) = @sent << bytes
    def redraw = nil
    def guard(_) = yield
    def binding_for(press) = @config.binding_for(press)
    def binding?(press) = !@config.binding_for(press).nil?
    def system_shortcut?(press) = @system_shortcuts.include?(press)
    def run_binding(press) = run_action(@config.binding_for(press))
    def run_action(action, _what = nil) = @bound << action
  end
end
