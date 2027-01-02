# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'time'
require 'shaka/timings_report'
require 'shaka/github/timings_comment'
require 'shaka/publication/publication'
require 'shaka/publication/timings_details'

# Self-contained fixtures for --by agent and --by author breakdown tests.
module TimingsReportBreakdownFixtures
  USAGE_COLUMN = {
    'label' => 'claude', 'provider' => 'anthropic', 'model' => 'claude-opus-5-6', 'routed' => 'UNKNOWN',
    'effort' => 'high', 'credits' => 'UNKNOWN', 'usd' => '$1.00', 'input' => '1', 'cached_input' => '0',
    'output' => '1', 'reasoning_output' => 'UNKNOWN', 'cache_writes' => 'UNKNOWN'
  }.freeze

  private

  def run_report(pulls, *extra)
    output, = capture_io do
      arguments = ['report', '--repository', 'shakacode/shaka', '--since', '2026-11-01', *extra]
      assert_equal 0, Shaka::TimingsReport.run(arguments, fetch: ->(_options) { pulls })
    end
    output
  end

  def json_report(pulls, *extra) = JSON.parse(run_report(pulls, *extra, '--format', 'json'))

  def make_pull(number, merged, steps, **opts)
    body = pull_body(number, steps, opts[:identity], opts[:active_ms])
    { 'number' => number, 'url' => "https://github.com/shakacode/shaka/pull/#{number}", 'mergedAt' => merged,
      'createdAt' => '2026-11-03T11:00:00Z', 'isCrossRepository' => opts.fetch(:cross, false), 'body' => body,
      'author' => (opts[:author] ? { 'login' => opts[:author] } : nil) }.compact
  end

  def pull_body(number, steps, identity, active_ms)
    timing = ('<!-- task-timing {"task_started_at":"2026-11-03T10:00:00Z"} -->' if number == 1)
    hidden = [Shaka::TimelineSteps.hidden(steps), timing, agent_time_line(number, active_ms)].compact.join("\n")
    opening = identity ? "#{identity}\n\n" : ''
    "<!-- shaka:begin -->\n#{opening}<!-- shaka:estimated-cost -->\n<details>\n" \
      "<summary>Timings · historical</summary>\n\n#{hidden}\n</details>\n<!-- shaka:end -->"
  end

  def agent_time_line(number, active_ms)
    return unless active_ms

    session = { 'id' => format('%016x', number), 'host' => 'Codex', 'active_ms' => active_ms,
                'model_ms' => active_ms, 'waiting_ms' => 0, 'between_turns_ms' => 0, 'tools' => {} }
    Shaka::AgentTime.hidden([session])
  end

  def timed_step(command, minute, duration_ms, exit: 0)
    at = (Time.utc(2026, 11, 3, 10, 0) + (minute * 60)).iso8601
    { 'id' => format('%016x', (minute * 1000) + duration_ms), 'command' => command, 'at' => at,
      'duration_ms' => duration_ms, 'exit' => exit, 'check' => ('validate' if command == 'evidence run') }.compact
  end

  def two_round_steps
    [timed_step('evidence run', 10, 600_000, exit: 1), timed_step('evidence run', 21, 540_000),
     timed_step('review run', 30, 300_000), timed_step('review run', 31, 300_000),
     timed_step('evidence run', 40, 600_000), timed_step('review run', 50, 120_000),
     timed_step('post-implementation run', 55, 60_000, exit: 1),
     timed_step('post-implementation run', 57, 60_000)]
  end

  def sample_agent_pulls
    claude = '🤖 Claude Code · Anthropic · claude-opus-5-6 · high - AI spend: $12.82'
    archived = "<!-- shaka:usage-archive-inventory deadbeef -->\n\n#{claude}"
    [make_pull(1, '2026-11-03T12:00:00Z', two_round_steps, identity: claude, author: 'alice', active_ms: 1_200_000),
     make_pull(2, '2026-11-03T15:00:00Z', [timed_step('evidence run', 5, 60_000)],
               identity: archived, author: 'bob', active_ms: 600_000),
     make_pull(3, '2026-11-03T13:00:00Z', [timed_step('evidence run', 5, 60_000)],
               identity: '🤖 Codex - AI spend: $1.44', author: 'alice', active_ms: 900_000)]
  end

  def sample_author_pulls
    [make_pull(1, '2026-11-03T12:00:00Z', two_round_steps,
               identity: '🤖 Codex · OpenAI · gpt-6.3-astra · high', author: 'alice', active_ms: 900_000),
     make_pull(2, '2026-11-03T14:00:00Z', [timed_step('evidence run', 5, 60_000)],
               identity: '🤖 Claude Code · Anthropic · claude-opus-5-6 · medium', author: 'alice'),
     make_pull(3, '2026-11-03T13:00:00Z', [timed_step('evidence run', 5, 60_000)],
               identity: '🤖 Antigravity · Google · gemini-4-neon · high')]
  end

  def rendered_linked_pull(steps)
    url = 'https://github.com/shakacode/shaka/pull/1#issuecomment-88'
    timeline = { 'opened' => Time.utc(2026, 11, 3, 10, 0), 'merged' => Time.utc(2026, 11, 3, 12, 0),
                 'labels' => [], 'steps' => steps, 'agent_time' => [], 'timings_comment' => url }
    rendered = Shaka::TimingsDetails.comment(timeline, 'UTC')
    body = "<!-- shaka:begin -->\n#{Shaka::Publication.description(published_content, nil, nil, nil, timeline)}" \
           '<!-- shaka:end -->'
    [rendered, { 'number' => 1, 'url' => 'https://github.com/shakacode/shaka/pull/1',
                 'author' => { 'login' => 'alice' }, 'createdAt' => '2026-11-03T10:00:00Z',
                 'mergedAt' => '2026-11-03T12:00:00Z', 'isCrossRepository' => false, 'body' => body,
                 'comments' => [decoy_comment, comment_record(url, rendered)] }]
  end

  def published_content
    { 'identity' => { 'agent' => 'Claude Code', 'provider' => 'Anthropic', 'model' => 'claude-opus-5-6',
                      'effort' => 'high' },
      'summary' => 'Add breakdown.', 'deployment' => 'none', 'steps_besides_merging' => 'none',
      'intent' => INTENT, 'verification' => VERIFICATION,
      'provenance' => { 'task_source' => 'description', 'initial_prompt' => 'EXCLUDED', 'requested_model' => nil,
                        'requested_effort' => nil, 'recommended_model' => 'm', 'recommended_effort' => 'medium',
                        'active_model' => 'm', 'active_effort' => 'high' },
      'usage' => { 'note' => 'Native usage is PARTIAL.',
                   'records' => [USAGE_RECORD.merge('columns' => [USAGE_COLUMN])] } }
  end

  def decoy_comment
    decoy_url = 'https://github.com/shakacode/shaka/pull/1#issuecomment-77'
    body = Shaka::TimingsComment.body('🤖 Other · P · M · low',
                                      Shaka::TimelineSteps.hidden([timed_step('evidence run', 1, 1000)]),
                                      Time.utc(2026, 11, 3, 11, 0))
    { 'url' => decoy_url, 'body' => body }
  end

  def comment_record(url, rendered)
    body = Shaka::TimingsComment.body('🤖 Claude Code · Anthropic · claude-opus-5-6 · high',
                                      rendered, Time.utc(2026, 11, 3, 11, 30))
    { 'url' => url, 'body' => body }
  end
end

# Grouping, Markdown rendering, CLI parsing, and parity with Timings comment rounds.
class TimingsReportBreakdownTest < Minitest::Test
  include TimingsReportBreakdownFixtures

  AGENT_HEADER = '| Coding agent | PRs | Task to merge (median) | Rounds (median) | Agent working (median) |'
  AUTHOR_HEADER = '| Author | PRs | Task to merge (median) | Rounds (median) | Agent working (median) |'

  def test_groups_by_coding_agent_in_json
    report = json_report(sample_agent_pulls, '--by', 'agent')
    refute report.key?('by_author')
    assert_equal(
      [{ 'agent' => 'Claude Code', 'pull_requests' => 2, 'median_task_to_merge_ms' => 14_400_000,
         'median_rounds' => 2, 'median_agent_working_ms' => 1_200_000 },
       { 'agent' => 'Codex', 'pull_requests' => 1, 'median_task_to_merge_ms' => 7_200_000,
         'median_rounds' => 1, 'median_agent_working_ms' => 900_000 }],
      report['by_agent']
    )
  end

  def test_groups_by_coding_agent_in_markdown
    markdown = run_report(sample_agent_pulls, '--by', 'agent')
    assert_includes markdown, "#{AGENT_HEADER}\n| --- | ---: | ---: | ---: | ---: |\n" \
                              "| Claude Code | 2 | 4h 0m | 2 | 20m |\n| Codex | 1 | 2h 0m | 1 | 15m |"
    refute_includes markdown, '| Author |'
  end

  def test_groups_by_author_in_json
    report = json_report(sample_author_pulls, '--by', 'author')
    refute report.key?('by_agent')
    assert_equal(
      [{ 'author' => 'alice', 'pull_requests' => 2, 'median_task_to_merge_ms' => 10_800_000,
         'median_rounds' => 2, 'median_agent_working_ms' => 900_000 },
       { 'author' => 'UNKNOWN', 'pull_requests' => 1, 'median_task_to_merge_ms' => 7_200_000,
         'median_rounds' => 1, 'median_agent_working_ms' => nil }],
      report['by_author']
    )
  end

  def test_groups_by_author_in_markdown
    markdown = run_report(sample_author_pulls, '--by', 'author')
    assert_includes markdown, "#{AUTHOR_HEADER}\n| --- | ---: | ---: | ---: | ---: |\n" \
                              "| alice | 2 | 3h 0m | 2 | 15m |\n| UNKNOWN | 1 | 2h 0m | 1 | — |"
    refute_includes markdown, '| Coding agent |'
  end

  def test_supports_both_dimensions_and_deduplicates_repeated_flag
    pulls = [make_pull(1, '2026-11-03T12:00:00Z', [timed_step('evidence run', 5, 60_000)],
                       identity: '🤖 Codex', author: 'alice')]
    flags = ['--by', 'agent', '--by', 'author', '--by', 'agent']
    report = json_report(pulls, *flags)
    markdown = run_report(pulls, *flags)

    assert_equal(%w[Codex alice], [report.dig('by_agent', 0, 'agent'), report.dig('by_author', 0, 'author')])
    assert_equal [1, 1], [markdown.scan('| Coding agent |').size, markdown.scan('| Author |').size]
  end

  # Rounds use the same grouping as the Timings comment's Rounds table, verified by rendering both.
  def test_rounds_match_the_timings_comment_rounds_table
    rendered, linked_pull = rendered_linked_pull(two_round_steps)
    rounds = rendered[/^### Rounds · (\d+)$/, 1].to_i
    report = json_report([linked_pull], '--by', 'agent', '--by', 'author')
    markdown = run_report([linked_pull], '--by', 'agent', '--by', 'author')

    assert_equal [2, ['Claude Code', 2], ['alice', 2]],
                 [rounds, report['by_agent'][0].values_at('agent', 'median_rounds'),
                  report['by_author'][0].values_at('author', 'median_rounds')]
    assert_includes markdown, "| Claude Code | 1 | 2h 0m | #{rounds} | — |"
    assert_includes markdown, "| alice | 1 | 2h 0m | #{rounds} | — |"
  end

  def test_omits_breakdowns_without_by_flag
    pulls = [make_pull(1, '2026-11-03T12:00:00Z', [timed_step('evidence run', 5, 60_000)],
                       identity: '🤖 Codex', author: 'alice')]
    report = json_report(pulls)
    refute report.key?('by_agent')
    refute report.key?('by_author')
    refute_includes run_report(pulls), '| Coding agent |'
  end

  def test_rejects_unknown_by_value_and_documents_by_in_help
    _output, error = capture_io do
      arguments = %w[report --repository shakacode/shaka --since 2026-11-01 --by model]
      assert_equal 1, Shaka::TimingsReport.run(arguments, fetch: ->(_options) { [] })
    end
    assert_includes error, 'shaka timings:'

    help, = capture_io { assert_equal 0, Shaka::TimingsReport.run(%w[report --help], fetch: ->(_options) { [] }) }
    assert_includes help, '--by agent|author'
  end
end

# Edge cases: forks, missing identity lines, missing timings records, empty groups, and cell escaping.
class TimingsReportBreakdownEdgesTest < Minitest::Test
  include TimingsReportBreakdownFixtures

  def test_skips_fork_pull_requests_in_breakdowns
    pulls = [
      make_pull(1, '2026-11-03T12:00:00Z', [timed_step('evidence run', 5, 60_000)],
                identity: '🤖 Codex', author: 'alice'),
      make_pull(2, '2026-11-03T14:00:00Z', two_round_steps,
                identity: '🤖 ForkAgent', author: 'contributor', active_ms: 900_000, cross: true)
    ]
    report = json_report(pulls, '--by', 'agent', '--by', 'author')
    assert_equal(%w[Codex], report['by_agent'].map { it['agent'] })
    assert_equal(%w[alice], report['by_author'].map { it['author'] })
  end

  def test_missing_identity_line_groups_as_unknown_and_ignores_body_decoys
    plain = make_pull(1, '2026-11-03T12:00:00Z', [timed_step('evidence run', 5, 60_000)])
    decoy = make_pull(2, '2026-11-03T13:00:00Z', [timed_step('evidence run', 5, 60_000)])
    decoy['body'] = decoy['body'].sub("</details>\n", "</details>\n\n```\n🤖 Fake · Provider · Model · low\n```\n")
    unread = make_pull(3, '2026-11-03T14:00:00Z', [timed_step('evidence run', 5, 60_000)],
                       identity: '🤖 UNKNOWN · gpt-test - AI spend: $1.00')

    report = json_report([plain, decoy, unread], '--by', 'agent')
    assert_equal([{ 'agent' => 'UNKNOWN', 'pull_requests' => 3, 'median_task_to_merge_ms' => 7_200_000,
                    'median_rounds' => 1, 'median_agent_working_ms' => nil }], report['by_agent'])
  end

  def partial_timings_pulls
    [make_pull(1, '2026-11-03T12:00:00Z', [], identity: '🤖 Antigravity', author: 'carol'),
     make_pull(2, '2026-11-03T13:00:00Z', [timed_step('evidence run', 5, 60_000)],
               identity: '🤖 Codex', author: 'alice'),
     make_pull(3, '2026-11-03T14:00:00Z', [], identity: '🤖 Claude Code', author: 'bob', active_ms: 300_000)]
  end

  def test_missing_timings_record_is_excluded_and_partial_records_show_no_data
    report = json_report(partial_timings_pulls, '--by', 'agent', '--by', 'author')
    assert_equal [3, 2], report.values_at('merged_pull_requests', 'with_timings')
    assert_equal([['Claude Code', nil, 300_000], ['Codex', 1, nil]],
                 report['by_agent'].map { it.values_at('agent', 'median_rounds', 'median_agent_working_ms') })
    assert_equal(%w[alice bob], report['by_author'].map { it['author'] })

    markdown = run_report(partial_timings_pulls, '--by', 'agent')
    assert_includes markdown, "| Claude Code | 1 | 3h 0m | — | 5m 0s |\n| Codex | 1 | 2h 0m | 1 | — |"
    refute_includes markdown, 'Antigravity'
  end

  def test_empty_group_when_no_pull_request_carries_timings
    pulls = [make_pull(1, '2026-11-03T12:00:00Z', [], identity: '🤖 Codex', author: 'alice'),
             make_pull(2, '2026-11-03T12:00:00Z', [timed_step('evidence run', 5, 60_000)],
                       identity: '🤖 Codex', author: 'bob', cross: true)]

    report = json_report(pulls, '--by', 'agent', '--by', 'author')
    assert_equal({ 'by_agent' => [], 'by_author' => [] }, report.slice('by_agent', 'by_author'))

    markdown = run_report(pulls, '--by', 'agent', '--by', 'author')
    assert_includes markdown, 'No merged pull request in this range carried timings.'
    refute_includes markdown, '| Coding agent |'
    refute_includes markdown, '| Author |'
  end

  def test_missing_identity_and_untimed_prs_keep_author_separate
    pulls = [make_pull(1, '2026-11-03T12:00:00Z', [timed_step('evidence run', 5, 60_000)], author: 'alice'),
             make_pull(2, '2026-11-03T13:00:00Z', [], author: 'alice')]

    report = json_report(pulls, '--by', 'agent', '--by', 'author')
    assert_equal([['UNKNOWN', 1]], report['by_agent'].map { it.values_at('agent', 'pull_requests') })
    assert_equal([['alice', 1]], report['by_author'].map { it.values_at('author', 'pull_requests') })
  end

  def test_recorded_zero_agent_working_time_is_kept_in_medians
    pulls = [0, 300_000, 1_200_000, nil].each_with_index.map do |active_ms, idx|
      make_pull(idx + 1, "2026-11-03T1#{idx + 2}:00:00Z", [timed_step('evidence run', 5, 60_000)],
                identity: '🤖 Codex', author: 'alice', active_ms:)
    end
    report = json_report(pulls, '--by', 'agent', '--by', 'author')
    assert_equal [300_000, 300_000],
                 [report.dig('by_agent', 0, 'median_agent_working_ms'),
                  report.dig('by_author', 0, 'median_agent_working_ms')]
  end

  def test_zero_only_agent_working_group_renders_zero_seconds
    pulls = [make_pull(1, '2026-11-03T12:00:00Z', [], identity: '🤖 Codex', author: 'alice', active_ms: 0)]
    report = json_report(pulls, '--by', 'agent', '--by', 'author')
    markdown = run_report(pulls, '--by', 'agent', '--by', 'author')

    assert_equal [0, 0], [report.dig('by_agent', 0, 'median_agent_working_ms'),
                          report.dig('by_author', 0, 'median_agent_working_ms')]
    assert_includes markdown, '| Codex | 1 | 2h 0m | — | 0s |'
    assert_includes markdown, '| alice | 1 | 2h 0m | — | 0s |'
    refute_includes markdown, 'No merged pull request in this range carried timings.'
  end

  def test_escapes_pipe_characters_in_agent_name_for_markdown
    pulls = [make_pull(1, '2026-11-03T12:00:00Z', [timed_step('evidence run', 5, 60_000)],
                       identity: '🤖 Agent | Custom · Provider · Model · low', author: 'alice')]

    assert_includes run_report(pulls, '--by', 'agent'), '| Agent \\| Custom | 1 | 2h 0m | 1 | — |'
  end
end
