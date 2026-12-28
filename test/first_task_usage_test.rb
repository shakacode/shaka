# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/first_task_usage'

class FirstTaskUsageTest < Minitest::Test
  def usage(time, input, cached, output)
    total = { inputTokens: input, cachedInputTokens: cached, outputTokens: output }
    JSON.generate(method: 'thread/tokenUsage/updated', emittedAtMs: time, params: { tokenUsage: { total: } })
  end

  def opened(time, code: 0)
    item = { type: 'commandExecution', command: '$helper pr open private/name', exitCode: code,
             aggregatedOutput: 'https://github.com/private/name/pull/1' }
    JSON.generate(method: 'item/completed', emittedAtMs: time, params: { item: })
  end

  def report(*lines)
    Shaka::Evaluation::FirstTaskUsage.new('gpt-6.3-astra').report(lines)
  end

  def test_split_at_successful_completion_without_recounting_cumulative_tokens
    result = report(usage(10, 100, 80, 2), opened(15, code: 1), opened(20), usage(50, 150, 120, 5))
    assert_equal 10, result[:through_open][:elapsed_ms]
    assert_equal 30, result[:after_open][:elapsed_ms]
    assert_equal [40, 10, 3], result[:after_open].values_at(:cached_input, :uncached_input, :output)
  end

  def test_cached_and_conservative_costs
    result = report(usage(10, 100, 80, 2), opened(20), usage(50, 150, 120, 5))
    assert_in_delta 0.000216, result[:after_open][:billed_dollars], 1e-10
    assert_in_delta 0.00052, result[:after_open][:cache_neutral_dollars], 1e-10
    refute_includes JSON.generate(result), 'private'
  end

  def test_refuses_ambiguous_incomplete_or_reset_sessions
    first = usage(10, 100, 80, 2)
    last = usage(50, 150, 120, 5)
    assert_raises(ArgumentError) { report(first, last) }
    assert_raises(ArgumentError) { report(first, opened(20)) }
    assert_raises(ArgumentError) { report(first, opened(20), opened(30), last) }
  end

  def test_invalid_counters_and_timestamps
    first = usage(10, 100, 80, 2)
    assert_raises(ArgumentError) { report(first, opened(20), usage(30, 90, 85, 3)) }
    assert_raises(ArgumentError) { report(first, opened(20), usage(30, 101, 90, 3)) }
    assert_raises(ArgumentError) { report(first, opened(20), usage(15, 110, 85, 3)) }
  end
end
