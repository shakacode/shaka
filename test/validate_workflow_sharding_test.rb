# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'
require 'yaml'

class ValidateWorkflowShardingTest < Minitest::Test
  MAIN_PUSH_GATE = "github.event_name == 'push' && github.ref == 'refs/heads/main'"
  PINNED_USE = %r{\A[\w.-]+/[\w./-]+@[0-9a-f]{40}\z}
  AGGREGATOR_KEYS = %w[CHANGES_RESULT DOCS_ONLY TEST_RESULT RUBOCOP_RESULT TEST_PLANS].freeze
  MERGED_DURATIONS = (1..8).to_h { ["Test#{it}", it.to_f] }.freeze
  SPLIT, NAMES, DOCS = %w[4f2a class-names documentation].map { |plan| (1..8).to_h { ["shard_#{it}", plan] } }
  AGGREGATOR_CASES = [
    [%w[success false success success], SPLIT, true], [%w[success false success success], NAMES, true],
    [%w[success true success skipped], DOCS, true], [%w[failure false success skipped], SPLIT, false],
    [%w[cancelled false success skipped], SPLIT, false], [%w[success false failure success], SPLIT, false],
    [%w[success false success failure], SPLIT, false], [%w[success false skipped success], {}, false],
    [%w[success false cancelled success], SPLIT, false], [['success', '', 'skipped', 'skipped'], {}, false],
    [%w[success true failure skipped], DOCS, false], [%w[success true success success], DOCS, false],
    # Shards that split the tests differently, or a shard that never said, could leave a test in no shard.
    [%w[success false success success], SPLIT.merge('shard_5' => 'class-names'), false],
    [%w[success false success success], SPLIT.except('shard_8'), false],
    [%w[success false success success], {}, false],
    # A shard that skipped its tests as documentation must agree with the changes job.
    [%w[success false success success], DOCS, false], [%w[success true success skipped], SPLIT, false]
  ].freeze

  def setup
    @path = File.expand_path('../.github/workflows/validate.yml', __dir__)
    @jobs = YAML.load_file(@path).fetch('jobs')
  end

  def test_pins_every_action_to_a_full_commit_sha_with_version_comment
    source = File.read(@path)
    uses = @jobs.values.flat_map { it.fetch('steps') }.filter_map { it['uses'] }

    refute_empty uses
    uses.each { |ref| assert_match(PINNED_USE, ref) && assert_includes(source, "#{ref} # v") }
  end

  def test_runs_eight_test_shards_with_non_blocking_main_only_duration_uploads
    job = @jobs.fetch('test')
    upload = step_using(job, 'actions/upload-artifact@')
    run_env = step_running(job, 'bin/run-tests').fetch('env')

    assert_equal [(1..8).to_a, false], [job.dig('strategy', 'matrix', 'shard'), job.dig('strategy', 'fail-fast')]
    refute run_env.key?('SHAKA_TEST_SHARD')
    assert_includes run_env.fetch('SHAKA_TEST_DURATIONS_OUT'), MAIN_PUSH_GATE
    assert_equal ["#{MAIN_PUSH_GATE} && steps.changes.outputs.docs_only != 'true'", true, true],
                 [upload['if'], upload['continue-on-error'], upload.dig('with', 'overwrite')]
  end

  def test_runs_rubocop_docs_nav_and_instruction_report_in_parallel_with_main_only_cache_save
    job = @jobs.fetch('rubocop')
    save = step_using(job, 'actions/cache/save@')

    refute job.key?('env')
    assert step_using(job, 'actions/cache/restore@')['continue-on-error']
    assert_equal '${{ runner.temp }}/rubocop-cache', step_running(job, 'rubocop').dig('env', 'RUBOCOP_CACHE_ROOT')
    assert_equal [MAIN_PUSH_GATE, true], [save['if'], save['continue-on-error']]
    assert step_running(job, 'bin/report-instruction-growth') && step_running(job, 'bin/check-docs-navigation')
  end

  def test_cache_durations_job_merges_eight_shards_only_on_main_without_blocking_validate
    job = @jobs.fetch('cache-durations')
    merge_step = job.fetch('steps').find { |step| step['name'] == 'Merge shard durations' }

    assert_equal %w[changes validate], job['needs']
    assert_includes job['if'], MAIN_PUSH_GATE
    refute_includes @jobs.dig('validate', 'needs'), 'cache-durations'
    assert_merge_step_behavior(merge_step.fetch('run'))
  end

  def test_validate_aggregator_enforces_required_job_outcomes
    job = @jobs.fetch('validate')
    script = job.fetch('steps').first.fetch('run')

    assert_equal [%w[changes test rubocop], 'always()'], [job['needs'], job['if']]
    AGGREGATOR_CASES.each do |values, plans, expected|
      out, st = run_step(AGGREGATOR_KEYS.zip([*values, JSON.generate(plans)]).to_h, script)
      assert_equal expected, st.success?, "#{values.inspect} #{plans}: #{out}"
    end
  end

  private

  def step_using(job, prefix) = job.fetch('steps').find { |step| step['uses'].to_s.start_with?(prefix) }

  def step_running(job, text) = job.fetch('steps').find { |step| step['run'].to_s.include?(text) }

  def run_step(env, command) = Open3.capture2e(env, 'bash', '-c', command)

  def write_shard_durations(dir, range)
    range.each { |n| File.write(File.join(dir, "shard-#{n}-durations.json"), %({"Test#{n}":#{n}.0})) }
  end

  def assert_merge_step_behavior(command)
    Dir.mktmpdir('merge-step') do |runner_temp|
      shards = File.join(runner_temp, 'shard-durations').tap { FileUtils.mkdir_p(it) }
      write_shard_durations(shards, 1..7)
      refute_predicate run_step({ 'RUNNER_TEMP' => runner_temp }, command).last, :success?

      write_shard_durations(shards, 8..8)
      output, status = run_step({ 'RUNNER_TEMP' => runner_temp }, command)
      assert_predicate status, :success?, output
      assert_equal MERGED_DURATIONS, JSON.parse(File.read(File.join(runner_temp, 'shaka-test-durations.json')))
    end
  end
end
