# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'
require 'yaml'

class ValidateWorkflowShardingTest < Minitest::Test
  MAIN_PUSH_GATE = "github.event_name == 'push' && github.ref == 'refs/heads/main'"
  PINNED_USE = %r{\A[\w.-]+/[\w./-]+@[0-9a-f]{40}\z}
  AGGREGATOR_CASES = [
    [{ 'CHANGES_RESULT' => 'success', 'DOCS_ONLY' => 'false', 'TEST_RESULT' => 'success',
       'RUBOCOP_RESULT' => 'success' }, true],
    [{ 'CHANGES_RESULT' => 'success', 'DOCS_ONLY' => 'true', 'TEST_RESULT' => 'skipped',
       'RUBOCOP_RESULT' => 'skipped' }, true],
    [{ 'CHANGES_RESULT' => 'failure', 'DOCS_ONLY' => '', 'TEST_RESULT' => 'skipped',
       'RUBOCOP_RESULT' => 'skipped' }, false],
    [{ 'CHANGES_RESULT' => 'cancelled', 'DOCS_ONLY' => '', 'TEST_RESULT' => 'skipped',
       'RUBOCOP_RESULT' => 'skipped' }, false],
    [{ 'CHANGES_RESULT' => 'success', 'DOCS_ONLY' => 'false', 'TEST_RESULT' => 'failure',
       'RUBOCOP_RESULT' => 'success' }, false],
    [{ 'CHANGES_RESULT' => 'success', 'DOCS_ONLY' => 'false', 'TEST_RESULT' => 'success',
       'RUBOCOP_RESULT' => 'failure' }, false],
    [{ 'CHANGES_RESULT' => 'success', 'DOCS_ONLY' => 'false', 'TEST_RESULT' => 'skipped',
       'RUBOCOP_RESULT' => 'success' }, false],
    [{ 'CHANGES_RESULT' => 'success', 'DOCS_ONLY' => 'false', 'TEST_RESULT' => 'cancelled',
       'RUBOCOP_RESULT' => 'success' }, false],
    [{ 'CHANGES_RESULT' => 'success', 'DOCS_ONLY' => '', 'TEST_RESULT' => 'skipped',
       'RUBOCOP_RESULT' => 'skipped' }, false],
    [{ 'CHANGES_RESULT' => 'success', 'DOCS_ONLY' => 'true', 'TEST_RESULT' => 'failure',
       'RUBOCOP_RESULT' => 'skipped' }, false]
  ].freeze

  def setup
    @path = File.expand_path('../.github/workflows/validate.yml', __dir__)
    @workflow = YAML.load_file(@path)
    @jobs = @workflow.fetch('jobs')
  end

  def test_pins_every_action_to_a_full_commit_sha_with_version_comment
    source = File.read(@path)
    uses = @jobs.values.flat_map { |job| job.fetch('steps') }.filter_map { |step| step['uses'] }

    refute_empty uses
    uses.each do |ref|
      assert_match PINNED_USE, ref
      assert_includes source, "#{ref} # v"
    end
  end

  def test_runs_four_test_shards_with_main_only_duration_uploads
    job = @jobs.fetch('test')
    upload = step_using(job, 'actions/upload-artifact@')

    assert_equal [1, 2, 3, 4], job.dig('strategy', 'matrix', 'shard')
    refute job.dig('strategy', 'fail-fast')
    assert step_using(job, 'actions/cache/restore@')
    assert_includes step_running(job, 'bin/run-tests').dig('env', 'SHAKA_TEST_DURATIONS_OUT'), MAIN_PUSH_GATE
    assert_equal MAIN_PUSH_GATE, upload['if']
    assert upload.dig('with', 'overwrite')
  end

  def test_runs_rubocop_docs_nav_and_instruction_report_in_parallel_with_main_only_cache_save
    job = @jobs.fetch('rubocop')
    runs = job.fetch('steps').filter_map { |step| step['run'] }
    save = step_using(job, 'actions/cache/save@')

    assert_equal 'changes', job['needs']
    assert step_using(job, 'actions/cache/restore@')
    assert_equal MAIN_PUSH_GATE, save['if']
    assert(runs.any? { |cmd| cmd.include?('bin/report-instruction-growth') })
    assert_includes runs, 'ruby bin/check-docs-navigation'
    assert_includes runs, 'bundle exec rubocop'
  end

  def test_cache_durations_job_merges_four_shards_only_on_main_without_blocking_validate
    job = @jobs.fetch('cache-durations')
    merge_step = job.fetch('steps').find { |step| step['name'] == 'Merge shard durations' }

    assert_equal %w[changes test], job['needs']
    assert_includes job['if'], MAIN_PUSH_GATE
    refute_includes @jobs.dig('validate', 'needs'), 'cache-durations'
    assert_merge_step_behavior(merge_step.fetch('run'))
  end

  def test_validate_aggregator_enforces_required_job_outcomes
    job = @jobs.fetch('validate')
    script = job.fetch('steps').first.fetch('run')

    assert_equal %w[changes test rubocop], job['needs']
    assert_equal 'always()', job['if']
    AGGREGATOR_CASES.each do |env, expected|
      output, status = Open3.capture2e(env, 'bash', '-c', script)

      assert_equal expected, status.success?, "#{env.inspect}: #{output}"
    end
  end

  private

  def step_using(job, prefix) = job.fetch('steps').find { |step| step['uses'].to_s.start_with?(prefix) }

  def step_running(job, text) = job.fetch('steps').find { |step| step['run'].to_s.include?(text) }

  def run_merge_step(runner_temp, command)
    Open3.capture2e({ 'RUNNER_TEMP' => runner_temp }, 'bash', '-euo', 'pipefail', '-c', command)
  end

  def write_shard_durations(dir, range)
    range.each { |n| File.write(File.join(dir, "shard-#{n}-durations.json"), %({"Test#{n}":#{n}.0})) }
  end

  def assert_merge_step_behavior(command)
    Dir.mktmpdir('merge-step') do |runner_temp|
      shards = File.join(runner_temp, 'shard-durations').tap { FileUtils.mkdir_p(it) }
      write_shard_durations(shards, 1..3)
      refute_predicate run_merge_step(runner_temp, command).last, :success?

      write_shard_durations(shards, 4..4)
      output, status = run_merge_step(runner_temp, command)
      assert_predicate status, :success?, output
      assert_equal({ 'Test1' => 1.0, 'Test2' => 2.0, 'Test3' => 3.0, 'Test4' => 4.0 },
                   JSON.parse(File.read(File.join(runner_temp, 'shaka-test-durations.json'))))
    end
  end
end
