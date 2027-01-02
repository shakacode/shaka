# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/github'

# `gh pr checks` gives a commit status a zero completion time, so its real one comes from the head's status history.
class StatusTimesTest < Minitest::Test
  HEAD = 'a' * 40
  ZERO = '0001-01-01T00:00:00Z'
  TIMED = { 'name' => 'validate', 'state' => 'SUCCESS', 'bucket' => 'pass',
            'completedAt' => '2026-10-26T19:00:00Z' }.freeze
  STATUS = { 'name' => 'shaka/evidence', 'state' => 'SUCCESS', 'bucket' => 'pass', 'completedAt' => ZERO }.freeze
  Result = Struct.new(:exitstatus)

  def test_a_passing_status_gets_the_time_it_last_turned_green_beside_normal_checks
    history = [posted('success', 50), posted('success', 40), posted('failure', 30), posted('success', 10)]
    assert_equal [TIMED, STATUS.merge('completedAt' => at(40))], times([TIMED, STATUS], [history])
    assert_equal ["repos/owner/repo/commits/#{HEAD}/statuses?per_page=100&page=1"], @reads
  end

  def test_only_the_same_context_counts
    history = [posted('failure', 55, 'other'), posted('success', 50), posted('success', 20, 'other')]
    assert_equal at(50), times([STATUS], [history]).dig(0, 'completedAt')
  end

  def test_a_status_this_head_does_not_show_green_stays_undated
    [[], [posted('pending', 50), posted('success', 40)], [posted('success', 50, 'other')]].each do |history|
      assert_equal [STATUS], times([STATUS], [history])
    end
  end

  def test_the_green_run_can_start_on_a_later_page
    first = Array.new(100) { posted('success', 50) }
    assert_equal at(20), times([STATUS], [first, [posted('success', 20), posted('failure', 10)]]).dig(0, 'completedAt')
  end

  def test_a_history_too_long_to_read_whole_dates_nothing
    page = Array.new(100) { posted('success', 50) }
    assert_equal [STATUS], times([STATUS], Array.new(11) { page })
    assert_equal 10, @reads.size
  end

  def test_an_unreadable_history_keeps_the_checks
    assert_equal [TIMED, STATUS], times([TIMED, STATUS], nil)
  end

  def test_checks_that_need_no_date_read_no_history
    rows = [TIMED, STATUS.merge('state' => 'PENDING', 'bucket' => 'pending')]
    assert_equal rows, times(rows, nil)
    assert_empty @reads
  end

  private

  def at(minute) = "2026-10-26T19:#{minute}:00Z"

  def posted(state, minute, context = 'shaka/evidence')
    { 'context' => context, 'state' => state, 'created_at' => at(minute) }
  end

  # Answers the check list, then one page of the head's statuses per read; nil pages refuse the read.
  def times(rows, pages)
    @reads = []
    runner = lambda do |argv, **|
      next [JSON.generate(rows), '', Result.new(0)] if argv[1, 2] == %w[pr checks]

      @reads << argv[2]
      pages ? [JSON.generate(pages.fetch(@reads.size - 1)), '', Result.new(0)] : ['', 'HTTP 403', Result.new(1)]
    end
    Shaka::GitHub.new('owner/repo', 7, runner:).check_times(HEAD)
  end
end
