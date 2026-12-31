# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/worker_plan'
require 'open3'
require 'yaml'
require 'json'

class ValidateWorkflowShardingTest < Minitest::Test
  MAIN_PUSH_GATE = "github.event_name == 'push' && github.ref == 'refs/heads/main'"
  PINNED_USE = %r{\A[\w.-]+/[\w./-]+@[0-9a-f]{40}\z}
  AGGREGATOR_KEYS = %w[CHANGES_RESULT DOCS_ONLY TEST_RESULT RUBOCOP_RESULT].freeze
  AGGREGATOR_CASES = [
    [%w[success false success success], true], [%w[success true success skipped], true],
    [%w[failure false skipped skipped], false], [%w[cancelled false skipped skipped], false],
    [%w[success false failure success], false], [%w[success false success failure], false],
    [%w[success false skipped success], false], [%w[success false cancelled success], false],
    [['success', '', 'skipped', 'skipped'], false], [%w[success true failure skipped], false],
    [%w[success true skipped skipped], false], [%w[success true success success], false]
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

  def test_shards_start_without_waiting_for_another_job
    assert_empty @jobs.fetch('test').slice('needs', 'if')
  end

  def test_shards_check_for_documentation_like_the_changes_job_and_then_do_nothing_more
    detectors = @jobs.values_at('changes', 'test').map { |job| step_running(job, 'trusted_classifier')['run'] }
    later = @jobs.dig('test', 'steps').drop_while { it['id'] != 'changes' }.drop(1)

    assert_equal 1, detectors.uniq.size
    assert(later.all? { it['if'].include?("steps.changes.outputs.docs_only != 'true'") })
  end

  # A split read from anywhere but the checked-out commit could differ between shards and leave a test in none.
  def test_every_shard_splits_the_tests_by_the_committed_class_times
    path = step_running(@jobs.fetch('test'), 'bin/run-tests').dig('env', 'SHAKA_TEST_DURATIONS')
    times = WorkerPlan.read(File.expand_path("../#{path}", __dir__))

    assert_equal 'test/support/class_times.json', path
    refute_empty times
    assert(times.values.all?(&:positive?))
  end

  def test_arm_uses_twelve_shards_and_main_keeps_eight
    job = @jobs.fetch('test')
    push = (1..8).to_a.to_json
    arm = (1..12).to_a.to_json
    assert_equal "${{ fromJSON(github.event_name == 'push' && '#{push}' || '#{arm}') }}",
                 job.dig('strategy', 'matrix', 'shard')
    refute job.fetch('strategy').fetch('fail-fast')
  end

  def test_duration_uploads_are_non_blocking_and_main_only
    job = @jobs.fetch('test')
    upload = step_using(job, 'actions/upload-artifact@')
    run_env = step_running(job, 'bin/run-tests').fetch('env')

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

  def test_validate_aggregator_enforces_required_job_outcomes
    job = @jobs.fetch('validate')
    script = job.fetch('steps').first.fetch('run')

    assert_equal [%w[changes test rubocop], 'always()'], [job['needs'], job['if']]
    AGGREGATOR_CASES.each do |values, expected|
      out, st = run_step(AGGREGATOR_KEYS.zip(values).to_h, script)
      assert_equal expected, st.success?, "#{values.inspect}: #{out}"
    end
  end

  private

  def step_using(job, prefix) = job.fetch('steps').find { |step| step['uses'].to_s.start_with?(prefix) }

  def step_running(job, text) = job.fetch('steps').find { |step| step['run'].to_s.include?(text) }

  def run_step(env, command) = Open3.capture2e(env, 'bash', '-c', command)
end
