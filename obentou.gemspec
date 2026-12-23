# frozen_string_literal: true

require_relative "lib/obentou/version"

Gem::Specification.new do |spec|
  spec.name = "obentou"
  spec.version = Obentou::VERSION
  spec.authors = ["Kaíque Kandy Koga"]
  spec.summary = "A GPU-accelerated terminal emulator written and scripted in Ruby"
  spec.homepage = "https://github.com/kaiquekandykoga/obentou"
  spec.license = "BSD-3-Clause"
  spec.required_ruby_version = ">= 3.3"

  spec.files = Dir["lib/**/*.rb", "lib/obentou/shell_integration/*", "exe/*", "examples/*", "README.md", "LICENSE"]
  spec.bindir = "exe"
  spec.executables = ["obentou"]
  spec.metadata = { "rubygems_mfa_required" => "true", "source_code_uri" => spec.homepage }

  # The only runtime dependency: Ruby's own FFI, a bundled gem since Ruby 4.0.
  spec.add_dependency "fiddle", "~> 1.1"
end
