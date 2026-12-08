# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'

class RunTestsChangedTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir('run-tests-changed')
    @scratch = Dir.mktmpdir('selection-log')
    FileUtils.mkdir_p(File.join(@root, 'test'))
    write_test('Alpha')
    write_test('Beta')
    commit_base(@root)
  end

  def teardown
    FileUtils.rm_rf([@root, @scratch])
  end

  def test_the_runner_runs_nothing_when_no_test_reads_the_change
    write_unreferenced_page

    assert_equal "No test reads the changed files\n", run_changed('select-empty')
  end

  def test_unsafe_log_paths_do_not_change_selection_or_write_logs
    write_unreferenced_page
    checkout_log = File.join(@root, 'phases.jsonl')
    external_log = File.join(@scratch, 'phases.jsonl')

    # Repeat the checkout path to catch a log that would become input to the next run.
    [checkout_log, checkout_log, "#{external_log}/"].each do |log|
      output, status = run_runner(log)

      assert_predicate status, :success?, output
      assert_equal "No test reads the changed files\n", output
    end
    [checkout_log, external_log].each { |log| refute_path_exists log }
  end

  def test_selection_and_failure_use_the_same_relative_log_outside_the_checkout
    write_test('Alpha', assertion: "flunk 'sample failure'")

    output, status = run_runner('phases.jsonl', directory: @scratch)

    assert_equal 1, status.exitstatus, output
    entries = File.readlines(File.join(@scratch, 'phases.jsonl')).map { |line| JSON.parse(line) }
    assert_equal 'select-scoped', entries.fetch(0).fetch('phase')
    assert_equal({ 'failed_tests' => ['AlphaTest'] }, entries.fetch(1))
    refute_path_exists File.join(@root, 'phases.jsonl')
  end

  def test_selection_log_resolves_parent_segments_after_directory_symlinks
    write_unreferenced_page
    real_parent = File.join(@scratch, 'actual')
    FileUtils.mkdir_p(File.join(real_parent, 'child'))
    File.symlink('actual/child', File.join(@scratch, 'alias'))

    output, status = run_runner('alias/../phases.jsonl', directory: @scratch)

    assert_predicate status, :success?, output
    assert_equal 'select-empty', JSON.parse(File.read(File.join(real_parent, 'phases.jsonl'))).fetch('phase')
    refute_path_exists File.join(@scratch, 'phases.jsonl')
  end

  def test_a_scoped_run_reports_selection_and_only_runs_the_reachable_test
    File.open(File.join(@root, 'test/alpha_test.rb'), 'a') { |file| file.puts '# changed' }

    output = run_changed('select-scoped')

    assert_includes output, 'Running 1 test files the change can reach'
    assert_includes output, 'Total: 1 runs'
  end

  def test_an_unmapped_change_reports_the_reason_and_runs_both_tests
    File.write(File.join(@root, 'unmapped.txt'), "Unknown input\n")
    File.open(File.join(@root, '.git/info/exclude'), 'a') { |file| file.puts 'bin/validation_phase.rb' }
    File.write(File.join(@root, 'bin/validation_phase.rb'), "abort 'unexpected phase helper'\n")

    output = run_changed('select-full-unmapped')

    assert_includes output, 'Running the whole suite (change cannot be mapped to tests: "unmapped.txt")'
    assert_includes output, 'Total: 2 runs'
  end

  private

  def write_unreferenced_page
    FileUtils.mkdir_p(File.join(@root, 'internal'))
    File.write(File.join(@root, 'internal/notes.md'), "# Notes\n")
  end

  def write_test(name, assertion: 'assert true')
    File.write(File.join(@root, "test/#{name.downcase}_test.rb"), <<~RUBY)
      require 'minitest/autorun'
      class #{name}Test < Minitest::Test
        def test_example = #{assertion}
      end
    RUBY
  end

  def run_changed(expected_phase)
    log = File.join(@scratch, 'phases.jsonl')
    output, status = run_runner(log)

    assert_predicate status, :success?, output
    entry = JSON.parse(File.read(log))
    assert_equal expected_phase, entry.fetch('phase')
    assert_operator entry.fetch('duration_ms'), :>=, 0
    output
  end

  def run_runner(log, directory: @root)
    command = ['bundle', 'exec', RbConfig.ruby, File.join(@root, 'bin/run-tests'), '--changed', 'main']
    Open3.capture2e(runner_environment(log), *command, chdir: directory)
  end

  def runner_environment(log)
    { 'SHAKA_PHASE_LOG' => log, 'SHAKA_TEST_WORKERS' => '1',
      'SHAKA_TEST_DURATIONS' => File.join(@scratch, 'durations.json'),
      'BUNDLE_GEMFILE' => File.expand_path('../Gemfile', __dir__) }
  end

  def commit_base(root)
    %w[bin/run-tests test/support/changed_tests.rb test/support/worker_plan.rb].each do |path|
      FileUtils.mkdir_p(File.join(root, File.dirname(path)))
      FileUtils.cp(File.expand_path("../#{path}", __dir__), File.join(root, path))
    end
    [%w[init --quiet --initial-branch=main], %w[add .], %w[commit --quiet -m base]].each do |args|
      system('git', '-C', root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
             '-c', 'commit.gpgsign=false', *args, exception: true)
    end
  end
end
