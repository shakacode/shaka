# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/host_round_fixture'

# A later commit, refused both before its delegates start and when a report arrives anyway.
class LocalReviewHostRoundNextCommitTest < Minitest::Test
  include HostRoundFixture

  def test_the_next_commit_waits_for_the_last_findings_to_be_settled
    with_change do |head|
      recorded(head, 'claude', findings: 1)
      fixed = change('second')
      assert_refused_twice(fixed, "Record round 1's findings")
      triage(finding('open'))
      assert_refused_twice(fixed, 'Finding F1')
      triage(finding('fixed', commit: fixed))

      assert_nil prompt_refusal(fixed)
      assert_equal 2, recorded(fixed, 'claude').fetch('round')
    end
  end

  def test_a_commit_without_the_recorded_fix_is_refused
    with_change do |head|
      recorded(head, 'claude', findings: 1)
      triage(finding('fixed', commit: change('second')))
      git(@root, 'switch', '--quiet', '--detach', head)

      assert_refused_twice(change('third'), 'does not build on')
    end
  end

  # Break caught: the comment kept the older, higher limit.
  def test_a_lowered_limit_stops_the_next_council_and_reaches_the_comment
    with_lowered_limit do |later|
      assert_includes prompt_refusal(later), 'round cap (1) reached'
      assert_equal 1, saved_limit
    end
  end

  # Break caught: a reached limit hid that the base had moved, which needs a fresh file instead.
  def test_a_moved_base_is_reported_before_the_limit
    with_lowered_limit do |later, reviewed|
      assert_includes prompt_refusal(later, base: reviewed), 'This ledger uses base'
      assert_equal 5, saved_limit
    end
  end

  # Break caught: the refused check saved the lowered limit, although nothing was recorded.
  def test_a_report_past_a_lowered_limit_leaves_the_file_unchanged
    with_lowered_limit { |later| assert_includes refused(later, 'claude'), 'round cap (1) reached' }
  end

  def test_a_limit_removed_from_settings_stops_neither_step
    with_change do |head|
      recorded(head, 'claude')
      File.write(@ledger, JSON.generate(JSON.parse(saved).merge('local_max_rounds' => 1)))
      later = change('second')

      assert_nil prompt_refusal(later)
      assert_equal 2, recorded(later, 'claude').fetch('round')
    end
  end

  private

  # One commit reviewed under a limit of 5, with the settings now allowing 1.
  def with_lowered_limit
    with_change('local_max_rounds' => 1) do |head|
      recorded(head, 'claude')
      File.write(@ledger, JSON.generate(JSON.parse(saved).merge('local_max_rounds' => 5)))
      yield change('second'), head
    end
  end

  def saved_limit = JSON.parse(saved).fetch('local_max_rounds')

  def assert_refused_twice(head, reason)
    assert_includes prompt_refusal(head).to_s, reason
    assert_includes refused(head, 'claude'), reason
  end
end
