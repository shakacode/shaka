# frozen_string_literal: true

require_relative 'throughput_helper'
require 'shaka/published_timing'

# The ready time is when the current head's required checks and configured reviews last turned green.
class ThroughputReadyTest < Minitest::Test
  include ThroughputHelper

  def test_ready_time_waits_for_every_required_review
    rows = [check('validate', '2026-10-26T19:00:00Z'), check('claude-review', '2026-10-26T19:19:00Z'),
            check('codex-review', '2026-10-26T19:40:00Z', 'fail')]
    jobs = %w[claude-review codex-review]
    assert_equal Time.utc(2026, 10, 26, 19, 19), at(rows, jobs, 'one')
    assert_nil at(rows, jobs, 'all')
    assert_equal :unknown, at([check('validate', nil)], [], 'none')
    assert_equal :unknown, at([check('validate', '0001-01-01T00:00:00Z')], [], 'none')
  end

  def test_a_skipped_review_does_not_mark_the_ready_time
    rows = [check('validate', '2026-10-26T19:00:00Z'), check('claude-review', '2026-10-26T19:05:00Z', 'skipping'),
            check('codex-review', '2026-10-26T19:40:00Z')]
    assert_equal Time.utc(2026, 10, 26, 19, 40), at(rows, %w[claude-review codex-review], 'one')
  end

  def test_a_skipped_required_check_is_ready
    skipped = check('validate', READY.iso8601, 'skipping').merge('state' => 'SKIPPED')
    assert_equal READY, at([skipped], [], 'none')
  end

  def test_the_check_start_ignores_a_placeholder_suite_time
    commit = gql(HEAD, PUSH.iso8601, [check_run('validate', 'SUCCESS').merge('startedAt' => LATER.iso8601)])
    commit['checkSuites']['nodes'] << { 'createdAt' => '0001-01-01T00:00:00Z', 'checkRuns' => { 'nodes' => [] } }
    assert_equal PUSH.iso8601, Shaka::ThroughputStats.prompt_stamp(commit)
  end

  def test_an_earlier_commit_status_starts_ci
    commit = gql(HEAD, PUSH.iso8601, []).merge('status' => { 'contexts' => [{ 'createdAt' => START.iso8601 }] })
    assert_equal START.iso8601, Shaka::ThroughputStats.prompt_stamp(commit)
  end

  def test_republishing_the_same_head_keeps_the_earlier_check_start
    later = { 'task_started_at' => START, 'ci_started_at' => PUSH + 300 }
    rendered = describe('$4.12', timeline: later, pull: refresh_pull)
    assert_includes rendered, 'Prompt to CI 38m'
  end

  def test_an_update_after_the_gate_turned_green_shows_the_time_to_ready
    rendered = describe('$4.12', timeline: push_times.merge('ready_at' => READY), pull: head_pull)
    assert_includes rendered, '· ready in 1h 19m'
    assert_includes rendered, 'CI to ready 41m'
  end

  def test_republishing_the_same_head_keeps_the_earlier_ready_time
    later = push_times.merge('ready_at' => LATER)
    rendered = describe('$4.12', timeline: later, pull: refresh_pull)
    assert_includes rendered, '· ready in 1h 19m'
  end

  def test_a_ready_time_replaces_one_no_timestamps_could_establish
    body = Shaka::ThroughputStats.update(filled_block, 't2' => 'UNKNOWN')
    rendered = describe('$4.12', timeline: push_times.merge('ready_at' => READY), pull: refresh_pull(body:))
    assert_includes rendered, '· ready in 1h 19m'
  end

  def test_a_green_gate_with_no_timestamp_renders_unknown
    rendered = describe('$4.12', timeline: push_times.merge('ready_at' => :unknown), pull: head_pull)
    assert_includes rendered, '· ready in UNKNOWN'
    assert_includes rendered, 'CI to ready not available'
  end

  def test_a_fork_carries_only_same_head_readiness_until_github_supplies_a_time
    body = Shaka::ThroughputStats.update(filled_block, 't3' => MERGED.iso8601)
    fork = refresh_pull(body:)
    fork['head']['repo'] = { 'full_name' => 'fork/repo' }
    assert_equal({ 'head' => HEAD, 'spend' => 'UNKNOWN', 't2' => READY.iso8601, 't2_unverified' => 'true' },
                 Shaka::ThroughputStats.state({}, { 'ready_at' => :unknown }, fork))
    assert_equal LATER.iso8601, Shaka::ThroughputStats.state({}, { 'ready_at' => LATER }, fork)['t2']
  end

  def test_a_merged_fork_reports_its_carried_readiness_as_unavailable
    fork = refresh_pull
    fork['head']['repo'] = { 'full_name' => 'fork/repo' }
    timeline = push_times.merge('opened' => START, 'merged' => MERGED, 'fork' => true)
    rendered = describe('$4.12', timeline:, pull: fork)
    body = "<!-- shaka:begin -->\n#{rendered}\n<!-- shaka:end -->"
    assert_includes body, 'Ready to merged 2h 5m · Ready time unverified'
    verdict = Shaka::PublishedTiming.check(body, head: HEAD, timeline:)
    assert_equal ['unavailable', 'GitHub readiness time unavailable.'], verdict.values_at('status', 'reason')
  end

  def test_a_watch_replaces_carried_fork_readiness_with_the_github_time
    observed = (READY + 3600.75).iso8601(9)
    pull = { 'headRefOid' => HEAD, 'isCrossRepository' => true }
    retained = Shaka::ThroughputStats.update(filled_block, 't2_unverified' => 'true')
    github = ThroughputFakeGitHub.new(retained, pull, [check('validate', observed)])
    publisher = Shaka::PrWatch::ThroughputPublisher.new(github, head: HEAD, review_jobs: [], wait: 'none')
    publisher.call(required: ['validate'])
    assert_equal [observed, nil], Shaka::ThroughputStats.read(github.patches.fetch(0)).values_at('t2', 't2_unverified')
  end

  def test_verification_flags_an_endpoint_missing_from_the_published_body
    rendered = describe('$4.12', timeline: push_times, pull: head_pull)
    body = "<!-- shaka:begin -->\n#{rendered}\n<!-- shaka:end -->"
    %w[ready_at merged].each do |endpoint|
      timeline = push_times.merge('opened' => START, endpoint => READY)
      verdict = Shaka::PublishedTiming.check(body, head: HEAD, timeline:)
      assert_equal 'unavailable', verdict['status']
      assert_includes verdict['reason'], 'elapsed endpoint'
    end
  end

  def test_a_new_head_does_not_keep_the_old_heads_ready_time
    pull = refresh_pull(sha: NEXT)
    assert_includes describe('$4.12', timeline: push_times, pull:), 'CI to ready pending'
    assert_includes describe('$4.12', timeline: push_times.merge('ready_at' => LATER), pull:), '· ready in 2h 0m'
  end

  private

  def at(rows, jobs, wait) = Shaka::ThroughputStats.ready_at(rows, required: ['validate'], review_jobs: jobs, wait:)
end
