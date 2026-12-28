# frozen_string_literal: true

require_relative 'test_helper'
require 'yaml'

# The nightly Windows suite runs in its own jobs, one per shard, beside the quick steps.
class WindowsWorkflowSuiteTest < Minitest::Test
  def setup
    @workflow = YAML.load_file(File.expand_path('../.github/workflows/windows.yml', __dir__))
    @steps = @workflow.dig('jobs', 'exercise', 'steps')
    @suite = @workflow.dig('jobs', 'suite')
  end

  def test_runs_the_full_suite_only_nightly_or_on_request
    on = @workflow['on'] || @workflow[true]

    assert_equal '17 14 * * *', on.dig('schedule', 0, 'cron')
    assert on.key?('workflow_dispatch')
    assert_equal "github.event_name == 'workflow_dispatch' || " \
                 "(github.event_name == 'schedule' && github.repository == 'shakacode/shaka')", @suite['if']
    refute_includes @steps.filter_map { |step| step['run'] }.join("\n"), 'windows-exercise suite'
  end

  def test_suite_shards_are_numbered_and_one_failure_leaves_the_others_running
    step = @suite.fetch('steps').last

    assert_equal [(1..8).to_a, false], [@suite.dig('strategy', 'matrix', 'shard'), @suite.dig('strategy', 'fail-fast')]
    assert_equal '${{ matrix.shard }}/${{ strategy.job-total }}', step.dig('env', 'SHAKA_SUITE_SHARD')
    assert_equal 'ruby bin/windows-exercise suite', step['run']
  end

  # The organization shares 20 job slots, and one pull request update needs about 16 of them.
  def test_a_manual_suite_run_leaves_job_slots_for_a_pull_request
    assert_equal "${{ github.event_name == 'workflow_dispatch' && 4 || 8 }}", @suite.dig('strategy', 'max-parallel')
  end

  def test_suite_prepares_the_runner_as_the_quick_steps_do
    suite = @suite.fetch('steps')

    assert_equal @steps.first(2), suite.first(2)
    assert_equal({ 'fetch-depth' => 0, 'persist-credentials' => false }, suite.dig(2, 'with'))
    assert_equal ruby_setups(@steps), ruby_setups(suite)
    assert_equal({ 'run' => 'bundle check' }, suite.fetch(5))
  end

  # The quick steps use the Ruby already on the runner, so only this suite covers the pinned one on Windows.
  def test_suite_uses_the_pinned_ruby
    versions = @suite.fetch('steps').filter_map { |step| step.dig('with', 'ruby-version') }

    assert_equal %w[.ruby-version .ruby-version], versions
  end

  private

  # Both setups without the documentation gate, which only the quick steps need, and the Ruby they name.
  def ruby_setups(steps)
    setups = steps.select { |step| step['uses'].to_s.start_with?('ruby/setup-ruby@') }
    setups.map do |step|
      step = step.except('if') if step['id'] == 'quick-ruby'
      step.merge('with' => step['with'].except('ruby-version'))
    end
  end
end
