# frozen_string_literal: true

require_relative 'test_helper'

class FirstTaskUsageTest < Minitest::Test
  COMMAND = File.expand_path('../eval/bin/first-task-usage', __dir__)

  def measure(opened, ending, outcome: 'handoff')
    input = JSON.generate(open: opened, end: ending, outcome:)
    Open3.capture3(RbConfig.ruby, COMMAND, 'gpt-6.3-astra', stdin_data: input)
  end

  def test_candidate_snapshots_count_each_token_once
    output, error, status = measure([274_025, 2_156_857, 2_078_346, 4788], [714_046, 7_316_659, 7_212_673, 11_155])
    assert_predicate status, :success?, error
    result = JSON.parse(output)
    assert_in_delta 1.6509464, result.dig('through_open', 'base_rate_cached_usd'), 1e-8
    after = result.fetch('after_open')
    assert_in_delta 2.5122108, after['base_rate_cached_usd'], 1e-8
    assert_in_delta 41.533096, after['base_rate_uncached_usd'], 1e-8
    assert_equal [440_021, 25_475, 5_134_327, 6367],
                 after.values_at('elapsed_ms', 'uncached_input', 'cached_input', 'output')
  end

  def test_stopped_run_preserves_wait_time_and_known_cost
    output, error, status = measure([500, 272_001, 0, 0], [900, 272_001, 0, 0], outcome: 'stopped')
    assert_predicate status, :success?, error
    result = JSON.parse(output)
    assert_equal 'stopped', result['outcome']
    assert_equal({ 'elapsed_ms' => 400, 'usage' => nil }, result['after_open'])
    assert_in_delta 2.176008, result.dig('through_open', 'base_rate_uncached_usd'), 1e-8
  end

  def test_invalid_or_reset_snapshots_never_echo_the_input
    [[99, 200, 80, 3], [110, 99, 80, 3], [110, 101, 85, 3], [110, 101, 80, 1], ['private']].each do |ending|
      output, error, status = measure([100, 100, 80, 2], ending)
      refute_predicate status, :success?
      assert_empty output
      refute_includes error, 'private'
    end
  end
end
