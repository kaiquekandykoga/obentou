# frozen_string_literal: true

require "rake/testtask"
require "rubocop/rake_task"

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
