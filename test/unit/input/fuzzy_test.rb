# frozen_string_literal: true

require "test_helper"

class FuzzyTest < Test::Unit::TestCase
  def search(texts, query)
    Obentou::Input::Fuzzy.new(texts).search(query).map { |index| texts[index] }
  end

  data("nothing" => "", "spaces" => "  ")
  test "finds everything in its order with" do |query|
    assert_equal %w[b a c], search(%w[b a c], query)
  end

  test "letter case does not matter" do
    assert_equal ["Copy Output"], search(["Copy Output", "paste"], "copy output")
    assert_equal ["ÉCOLE"], search(%w[ÉCOLE a], "école")
    assert_equal ["git push"], search(["git push"], "GIT")
  end

  test "a word matches when its characters come in this order" do
    assert_equal ["increase_font_size"], search(%w[increase_font_size size_font], "ifs")
    assert_empty search(%w[abc], "acb")
    assert_empty search(%w[abc], "abcc")
  end

  test "every word has to match, wherever it is" do
    texts = ["git push origin", "git pull", "push it"]
    assert_equal ["push it", "git push origin"], search(texts, "push it")
    assert_equal ["git push origin"], search(texts, "origin  git")
  end

  test "whole parts come before scattered letters, and starts of words before the middle" do
    texts = ["sxxcxan", "xscan", "x scan", "scan", "xsxcxaxn"]
    assert_equal ["x scan", "scan", "xscan", "sxxcxan", "xsxcxaxn"], search(texts, "scan")
    assert_equal %w[a_copy recopy], search(%w[recopy a_copy], "copy")
  end

  test "an entry with fewer scattered words is better" do
    texts = ["gxixt pxuxsxh", "git pxuxsxh", "legit push", "git push"]
    assert_equal texts.reverse, search(texts, "git push")
  end

  # Nobody types so many letters and leaves some out.
  test "a very long word has to be there as a whole" do
    text = "ab" * 50
    assert_equal([[text], [text]], ["b" * 20, "ba" * 40].map { |query| search([text], query) })
    assert_empty search([text], "b" * 40)
  end

  test "signs are no patterns" do
    assert_equal ["a.*b"], search(["axxb", "a.*b"], ".*")
    assert_equal ["ls -R"], search(["ls -R", "ls R"], "-r")
  end

  # The palette shows "Reload config" for what the configuration calls reload_config.
  data("_" => "reload_config", "-" => "reload-config", "several" => "re-load__config", "a part" => "reload_c",
       "a sign that is typed before the rest" => "reload_", "scattered letters" => "rld_cfg")
  test "a word with a sign between its parts finds them as words:" do |query|
    assert_equal ["Reload config"], search(["Reload", "Reload config", "Copy output"], query) - ["Reload"]
  end

  test "a text with the same signs comes before one with the same words" do
    texts = ["git lfs", "legit-lfs", "git_lfs", "git-lfs"]
    assert_equal ["git-lfs", "legit-lfs", "git lfs", "git_lfs"], search(texts, "git-lfs")
    assert_equal ["git_lfs", "git lfs", "git-lfs", "legit-lfs"], search(texts, "git_lfs")
    assert_equal ["git lfs", "git_lfs", "git-lfs", "legit-lfs"], search(texts, "git lfs")
  end

  test "words with a sign come before scattered letters" do
    assert_equal ["Copy output", "cxopy-output"], search(["cxopy-output", "Copy output"], "copy-output")
  end

  test "a sign before a word belongs to it" do
    texts = ["git push force", "git push --force", "git push -f"]
    assert_equal ["git push --force"], search(texts, "--force")
    assert_equal ["git push --force", "git push -f"], search(texts, "-f")
  end

  test "characters of several bytes match as a whole" do
    assert_equal ["弁当 屋"], search(["弁当 屋", "当弁"], "弁屋")
  end

  # The names of files have both forms on macOS.
  test "both forms that Unicode has for a character are the same" do
    ["caf\u00E9 \u304C", "cafe\u0301 \u304B\u3099"].repeated_permutation(2) do |text, query|
      assert_equal [text], search([text, "cafe"], query)
      assert_equal [text], search([text, "cafe"], query.upcase)
    end
  end

  # Nobody has to type the accent, but who does means it.
  test "a letter finds the ones with an accent in both forms, but not the other way round" do
    texts = %W[caf\u00E9 cafe\u0301 cafe]
    assert_equal texts, search(texts, "cafe")
    %W[caf\u00E9 cafe\u0301 CAF\u00C9 CAFE\u0301].each do |query|
      assert_equal texts.first(2), search(texts, query), query.dump
      assert_equal texts.first(2).map(&:upcase), search(texts.map(&:upcase), query), query.dump
    end
  end

  test "a capital that becomes two characters is found in both forms" do
    %W[\u0130zmir I\u0307zmir].repeated_permutation(2) { |text, query| assert_equal [text], search([text], query) }
  end

  # The time limit is far above what it needs, for slow computers.
  test "is quick with many long entries, whatever the query is" do
    texts = Array.new(10_000) { |index| "#{"a" * 90} #{index}" }
    fuzzy = Obentou::Input::Fuzzy.new(texts)
    queries = ["a", "ab", "#{"a" * 80}b", (["a"] * 20).join(" "), "a-" * 150, [*"a".."z"].join("-")]
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    queries.each { |query| fuzzy.search(query) }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 3
  end
end
