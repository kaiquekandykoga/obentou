# frozen_string_literal: true

require "rake/testtask"
require "rubocop/rake_task"
require_relative "script/release"

namespace :test do
  Rake::TestTask.new(:unit) do |task|
    task.description = "Run the headless unit tests"
    task.libs << "test"
    task.pattern = "test/unit/**/*_test.rb"
  end

  Rake::TestTask.new(:integration) do |task|
    task.description = "Run the tests that need a PTY, native libraries or a display"
    task.libs << "test"
    task.pattern = "test/integration/**/*_test.rb"
  end
end

desc "Run every test, the two groups at the same time"
multitask test: %w[test:unit test:integration]

RuboCop::RakeTask.new(:lint)

task default: %i[test lint]

namespace :release do
  release = Release.new(__dir__, checks: -> { system("bundle", "exec", "rake", chdir: __dir__) })

  {
    patch: "Release the next patch version, as 0.1.0 -> 0.1.1",
    minor: "Release the next minor version, as 0.1.1 -> 0.2.0",
    major: "Release the next major version, as 0.2.0 -> 1.0.0",
    current: "Release the version as it is, without a bump"
  }.each do |level, description|
    desc description
    task level do
      release.public_send(level)
    rescue Release::Error => e
      abort e.message
    end
  end
end
