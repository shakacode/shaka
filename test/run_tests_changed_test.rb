# frozen_string_literal: true

require_relative 'test_helper'
require 'open3'

class RunTestsChangedTest < Minitest::Test
  def test_the_runner_runs_nothing_when_no_test_reads_the_change
    Dir.mktmpdir('run-tests-changed') do |root|
      FileUtils.mkdir_p(File.join(root, 'test'))
      File.write(File.join(root, 'test/sentinel_test.rb'), "abort 'the runner started a test'\n")
      commit_base(root)
      File.write(File.join(root, 'CONTRIBUTING.md'), "# Contributor documentation\n")
      output, status = Open3.capture2e(RbConfig.ruby, File.join(root, 'bin/run-tests'), '--changed', 'main')

      assert_predicate status, :success?, output
      assert_equal "No test reads the changed files\n", output
    end
  end

  def test_the_runner_uses_the_trusted_classifier_for_contributor_prose
    Dir.mktmpdir('run-tests-prose') do |root|
      prepare_guidance_fixture(root)
      create_comparison_with_untrusted_classifier(root)
      File.write(File.join(root, 'AGENTS.md'), "# Updated guidance\n")
      output, status = run_guidance_checks(root)

      assert_predicate status, :success?, output
      assert_includes output, 'Running 1 test files the change can reach'
      refute_path_exists File.join(root, 'comparison-executed')
    end
  end

  def test_the_runner_keeps_code_examples_on_the_full_path
    Dir.mktmpdir('run-tests-prose') do |root|
      prepare_guidance_fixture(root)
      File.write(File.join(root, 'AGENTS.md'), "# Guidance\n\n```sh\ngit status\n```\n")
      output, status = run_guidance_checks(root, 'main')

      assert_predicate status, :success?, output
      assert_includes output, 'Running the whole suite'
    end
  end

  def test_the_runner_uses_the_default_commit_when_the_validation_ref_is_empty
    Dir.mktmpdir('run-tests-prose') do |root|
      prepare_guidance_fixture(root)
      stage_untrusted_classifier(root)
      output, status = run_guidance_checks(root, 'main', trusted: '')

      assert_predicate status, :success?, output
      assert_includes output, 'Running the whole suite'
      refute_path_exists File.join(root, 'comparison-executed')
    end
  end

  private

  def prepare_guidance_fixture(root)
    FileUtils.mkdir_p(File.join(root, 'test'))
    File.write(File.join(root, 'AGENTS.md'), "# Guidance\n")
    File.write(File.join(root, 'test/guidance_test.rb'), "require 'minitest/autorun'\n# AGENTS.md\n")
    File.write(File.join(root, 'test/unrelated_test.rb'), "require 'minitest/autorun'\n")
    commit_base(root)
    git(root, 'update-ref', 'refs/remotes/origin/main', 'HEAD')
  end

  def create_comparison_with_untrusted_classifier(root)
    git(root, 'checkout', '--quiet', '-b', 'comparison')
    File.write(File.join(root, 'bin/docs-only-change'), ": > comparison-executed\n")
    git(root, 'commit', '--quiet', '-am', 'Different classifier on comparison ref')
    git(root, 'checkout', '--quiet', 'main')
  end

  def stage_untrusted_classifier(root)
    File.write(File.join(root, 'AGENTS.md'), "# Updated guidance\n")
    File.write(File.join(root, 'bin/docs-only-change'), ": > comparison-executed\n")
    git(root, 'add', 'bin/docs-only-change')
  end

  def run_guidance_checks(root, comparison = 'comparison', trusted: 'main')
    Open3.capture2e({ 'SHAKA_BASE_REF' => trusted, 'SHAKA_TEST_WORKERS' => '1' },
                    RbConfig.ruby, File.join(root, 'bin/run-tests'), '--changed', comparison, chdir: root)
  end

  def commit_base(root)
    %w[bin/docs-only-change bin/run-tests test/support/changed_tests.rb test/support/worker_plan.rb].each do |path|
      FileUtils.mkdir_p(File.join(root, File.dirname(path)))
      FileUtils.cp(File.expand_path("../#{path}", __dir__), File.join(root, path))
    end
    [%w[init --quiet --initial-branch=main], %w[add .], %w[commit --quiet -m base]].each do |args|
      git(root, *args)
    end
  end

  def git(root, *)
    system('git', '-C', root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
           '-c', 'commit.gpgsign=false', *, exception: true)
  end
end
