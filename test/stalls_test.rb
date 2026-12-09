# frozen_string_literal: true

require_relative 'stalls_helper'

# The stall check flags an agent PR that went quiet, as #1528 did, and leaves deliberate waits alone.
class StallsTest < Minitest::Test
  include StallsHelper

  def test_an_agent_quiet_for_eighteen_hours_is_flagged_despite_later_human_and_bot_comments
    human = comment('## 🤖 AI-generated status review by a person', '2026-12-09T02:09:48Z')
    bot = comment("<!-- coderabbit-ai-generated:v1 -->\nSummary", '2026-12-08T20:00:00Z', login: 'coderabbitai[bot]')
    alert = scan([pull(comments: [human, bot])]).fetch('stalled').first

    assert_equal [1528, LAST_EDIT, 'unfinished_work_recorded', 2, 'Verifying the review fixes in the same PR.'],
                 alert.values_at('number', 'quiet_since', 'likely_cause', 'threshold_hours', 'state')
  end

  def test_an_agent_comment_counts_as_activity
    assert_empty numbers(scan([pull(comments: [takeover])]))
  end

  # Anyone can open a comment with a Shaka marker; only accounts with write access post as the agent.
  def test_a_marked_comment_from_an_outside_account_does_not_count
    %w[CONTRIBUTOR NONE].each do |association|
      assert_equal [1528], numbers(scan([pull(comments: [takeover(association)])])), association
    end
  end

  def test_a_bot_comment_without_a_bot_login_does_not_count
    bot = comment("<!-- shaka:reply:x -->\nBusy.", '2026-12-09T01:30:00Z', login: 'summary-app', type: 'Bot')

    assert_equal [1528], numbers(scan([pull(comments: [bot])]))
  end

  def test_a_bot_editing_the_description_does_not_reset_the_clock
    result = scan([pull(edited: '2026-12-09T02:00:00Z', editor: 'Bot')])

    assert_equal ['bot_edited_description'], numbers(result, 'evidence_incomplete')
  end

  def test_another_tools_marker_from_a_maintainer_does_not_count
    note = comment("<!-- release:notes -->\nShipping soon.", '2026-12-09T01:30:00Z')

    assert_equal [1528], numbers(scan([pull(comments: [note])]))
  end

  # The agent's hidden edit came before the bot's, so a bot edit past the threshold still proves the stall.
  def test_an_old_bot_edit_leaves_the_stall_certain
    result = scan([pull(edited: '2026-12-08T10:00:00Z', editor: 'Bot')])

    assert_equal [nil], numbers(result, 'evidence_incomplete')
  end

  def test_a_member_without_write_access_does_not_count
    read_only = scan([pull(comments: [takeover])], permissions: { 'justin808' => 'read' })

    assert_equal([[1528, nil]], read_only.fetch('stalled').map { it.values_at('number', 'evidence_incomplete') })
    assert_empty numbers(scan([pull(comments: [takeover])], permissions: { 'justin808' => 'write' }))
  end

  # An unreadable permission may hide the agent's own comment, so the stall is listed without certainty.
  def test_an_unverified_commenter_leaves_the_stall_uncertain
    result = scan([pull(comments: [takeover])], permissions: { 'justin808' => 'unavailable' })

    assert_equal ['permission_unavailable'], numbers(result, 'evidence_incomplete')
  end

  def test_a_head_with_more_checks_than_one_page_counts_as_pending
    crowded = pull(edited: '2026-12-08T23:15:00Z')
    crowded['commits']['nodes'][0]['commit']['statusCheckRollup']['contexts'] =
      { 'pageInfo' => { 'hasNextPage' => true }, 'nodes' => [{ 'status' => 'COMPLETED' }] }

    assert_empty numbers(scan([crowded]))
  end

  # GitHub's rollup reports FAILURE while another check is still running.
  def test_a_running_check_beside_a_failed_one_uses_the_longer_threshold
    mixed = pull(edited: '2026-12-08T23:15:00Z')
    mixed['commits']['nodes'][0]['commit']['statusCheckRollup']['contexts'] =
      { 'nodes' => [{ 'status' => 'COMPLETED' }, { 'status' => 'IN_PROGRESS' }, { 'state' => 'FAILURE' }] }

    assert_empty numbers(scan([mixed]))
  end

  def test_the_alert_comment_itself_does_not_clear_the_stall
    assert_equal [1528], numbers(scan([pull(comments: [alert_comment('Stalled.', '2026-12-09T02:00:00Z')])]))
  end

  def test_a_deliberate_wait_is_not_a_stall
    ['awaiting merge approval', 'awaiting answer', 'paused'].each do |reason|
      result = scan([pull(wip: RUNNING.merge('stopped_because' => reason))])

      assert_equal [[], { 'waiting' => 1 }], [numbers(result), result.fetch('skipped')], reason
    end
  end

  # Real notes put free text here, such as "Checkpoint risk exceeds the Auto limit.", and most name a wait.
  def test_a_free_text_stop_is_listed_but_not_flagged
    result = scan([pull(wip: RUNNING.merge('stopped_because' => 'deferred'))])

    assert_empty numbers(result)
    assert_equal [{ 'number' => 1528, 'stopped_because' => 'deferred' }], result.fetch('unrecognized_stops')
  end

  def test_an_interrupted_session_is_flagged_with_its_cause
    result = scan([pull(wip: RUNNING.merge('stopped_because' => 'interrupted'))])

    assert_equal ['interrupted'], numbers(result, 'likely_cause')
  end

  def test_running_with_everything_pushed_has_an_unknown_cause
    result = scan([pull(wip: RUNNING.merge('unfinished_work' => 'none'))])

    assert_equal ['unknown'], numbers(result, 'likely_cause')
  end

  def test_pending_checks_use_the_longer_threshold
    quiet_three_hours = pull(edited: '2026-12-08T23:15:00Z', checks: 'PENDING')

    assert_empty numbers(scan([quiet_three_hours]))
    assert_equal [6], numbers(scan([quiet_three_hours], now: NOW + (4 * 3600)), 'threshold_hours')
  end

  def test_a_higher_threshold_leaves_the_pull_request_alone
    assert_empty numbers(scan([pull], quiet_hours: 20))
  end

  def test_a_recent_commit_counts_as_activity
    assert_empty numbers(scan([pull(committed: '2026-12-09T01:00:00Z')]))
  end

  def test_pull_requests_without_a_note_or_from_forks_are_skipped
    result = scan([pull(body: 'Plain body.'), pull(cross_repository: true)])

    assert_empty numbers(result)
    assert_equal({ 'no_wip_details' => 1, 'fork' => 1 }, result.fetch('skipped'))
  end

  private

  def takeover(association = 'OWNER')
    comment("<!-- shaka:reply:takeover-3c69 -->\n🤖 Codex · OpenAI · gpt · medium\n\nTook over.",
            '2026-12-09T01:30:00Z', association:)
  end
end
