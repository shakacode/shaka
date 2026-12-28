# frozen_string_literal: true

require 'open3'
require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/first_task_usage'

class FirstTaskUsageTest < Minitest::Test
  def usage(time, input, cached, output)
    total = { inputTokens: input, cachedInputTokens: cached, outputTokens: output }
    JSON.generate(method: 'thread/tokenUsage/updated', emittedAtMs: time, params: { tokenUsage: { total: } })
  end

  def opened(time, code: 0)
    result = JSON.generate(repository: 'private/name', number: 1, url: 'https://github.com/private/name/pull/1',
                           openedOver: 'graphql')
    item = { type: 'commandExecution', command: '$helper pr open private/name', exitCode: code,
             aggregatedOutput: result }
    JSON.generate(method: 'item/completed', emittedAtMs: time, params: { item: })
  end

  def report(*lines, open_line: 2)
    Shaka::Evaluation::FirstTaskUsage.new('gpt-6.3-astra').report(lines, open_line:)
  end

  def test_split_at_successful_completion_without_recounting_cumulative_tokens
    result = report(usage(10, 100, 80, 2), opened(15, code: 1), opened(20), usage(50, 150, 120, 5), open_line: 3)
    assert_equal 10, result[:through_open][:elapsed_ms]
    assert_equal 30, result[:after_open][:elapsed_ms]
    assert_equal [40, 10, 3], result[:after_open].values_at(:cached_input, :uncached_input, :output)
  end

  def test_cached_and_conservative_costs
    result = report(usage(10, 100, 80, 2), opened(20), usage(50, 150, 120, 5))
    assert_in_delta 0.000216, result[:after_open][:base_rate_cached_usd], 1e-10
    assert_in_delta 0.00052, result[:after_open][:base_rate_uncached_usd], 1e-10
    refute_includes JSON.generate(result), 'private'
  end

  def test_refuses_failed_missing_or_incomplete_boundaries
    first = usage(10, 100, 80, 2)
    last = usage(50, 150, 120, 5)
    assert_raises(ArgumentError) { report(first, last) }
    assert_raises(ArgumentError) { report(first, opened(20, code: 1), last) }
  end

  def test_stopped_run_keeps_known_cost_without_inventing_a_zero
    result = report(usage(10, 272_001, 0, 0), opened(20))
    assert_nil result[:after_open]
    assert_in_delta 2.176008, result[:through_open][:base_rate_cached_usd], 1e-8
    refute result[:ended_at_completed_turn]
  end

  def test_selected_line_is_stable_across_readbacks_and_stopped_turns
    readback = { type: 'commandExecution', exitCode: 0, command: 'shaka pr open --help; gh pr view 1',
                 aggregatedOutput: 'https://github.com/private/name/pull/1' }
    read = JSON.generate(method: 'item/completed', emittedAtMs: 25, params: { item: readback })
    counters = [usage(10, 100, 80, 2), opened(20), read, usage(50, 150, 120, 5)]
    assert_equal 10, report(*counters)[:through_open][:elapsed_ms]
    refute report(*counters)[:ended_at_completed_turn]
    counters << JSON.generate(method: 'turn/completed', emittedAtMs: 55, params: { turn: { status: 'completed' } })
    assert report(*counters)[:ended_at_completed_turn]
  end

  def test_invalid_counters_and_timestamps
    first = usage(10, 100, 80, 2)
    assert_raises(ArgumentError) { report(first, opened(20), usage(30, 90, 85, 3)) }
    assert_raises(ArgumentError) { report(first, opened(20), usage(30, 101, 90, 3)) }
    assert_raises(ArgumentError) { report(first, opened(20), usage(15, 110, 85, 3)) }
  end
end

class FirstTaskUsageCommandTest < Minitest::Test
  def open_item
    output = JSON.generate(repository: 'example/fixture', number: 1, url: 'https://github.com/example/fixture/pull/1',
                           openedOver: 'graphql')
    { type: 'commandExecution', command: '$s pr open "$r" --head topic', exitCode: 0,
      aggregatedOutput: output }
  end

  def measure(line: 2)
    first = { inputTokens: 2_156_857, cachedInputTokens: 2_078_346, outputTokens: 4788 }
    last = { inputTokens: 7_316_659, cachedInputTokens: 7_212_673, outputTokens: 11_155 }
    item = open_item
    events = [counter(0, first), { method: 'item/completed', emittedAtMs: 274_025, params: { item: } }]
    events << counter(714_046, last)
    Open3.capture3(File.expand_path('../eval/bin/first-task-usage', __dir__), 'gpt-6.3-astra', line.to_s,
                   stdin_data: events.map(&:to_json).join("\n"))
  end

  def counter(milliseconds, totals)
    { method: 'thread/tokenUsage/updated', emittedAtMs: milliseconds, params: { tokenUsage: { total: totals } } }
  end

  def test_reproduces_candidate_run_without_printing_raw_events
    output, error, status = measure
    assert_predicate status, :success?
    assert_empty error
    refute_includes output, 'fixture'
    report = JSON.parse(output)
    assert_in_delta 1.6509464, report.dig('through_open', 'base_rate_cached_usd'), 1e-8
    assert_in_delta 2.5122108, report.dig('after_open', 'base_rate_cached_usd'), 1e-8
  end

  def test_wrong_line_refuses_without_echoing_the_command
    output, error, status = measure(line: 3)
    refute_predicate status, :success?
    assert_empty output
    refute_includes error, 'fixture'
  end
end
