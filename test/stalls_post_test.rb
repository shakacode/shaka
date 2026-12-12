# frozen_string_literal: true

require_relative 'stalls_helper'

# With --post, a confirmed stall gets alert text, and any other PR that shows an alert marker gets a clearance.
class StallsPostTest < Minitest::Test
  include StallsHelper

  def test_the_poster_gets_alert_text_for_a_stalled_pull_request
    (number, alert, cleared), = posts([pull])

    assert_equal 1528, number
    assert_includes alert, 'WIP Details lists unfinished work'
    assert_includes alert, LAST_EDIT
    assert_includes cleared, 'not flagged as stalled'
  end

  # Whoever last edited the description cannot put words into a comment posted under the caller's account.
  def test_the_alert_quotes_no_free_text_from_wip_details
    (_, alert), = posts([pull])

    %w[unfinished_work state next_action].each { refute_includes alert, RUNNING[it] }
  end

  # The poster clears only an alert its own account posted, so a PR showing a marker reaches it with no alert.
  # A removed note must not leave an earlier alert claiming a stall.
  def test_a_pull_request_showing_an_alert_marker_reaches_the_poster_to_clear_it
    recovered = pull(number: 9, committed: '2026-12-09T01:00:00Z', comments: marker)
    waiting = pull(number: 10, wip: RUNNING.merge('stopped_because' => 'awaiting merge approval'), comments: marker)
    no_note = pull(number: 12, body: 'Plain body.', comments: marker)
    fork = pull(number: 13, cross_repository: true, comments: marker)

    assert_equal([[9, nil], [10, nil], [12, nil]], posts([recovered, waiting, no_note, fork]).map { it.first(2) })
  end

  # An inconclusive scan, or a stop the check cannot read, neither posts a new alert nor clears an earlier one.
  def test_an_uncertain_stall_leaves_an_earlier_alert_untouched
    uncertain = pull(edited: '2026-12-09T02:00:00Z', editor: 'Bot', comments: marker)
    unread = pull(comments: marker).merge('commentsIncomplete' => true)
    unknown_stop = pull(number: 11, wip: RUNNING.merge('stopped_because' => 'deferred'), comments: marker)

    assert_empty posts([uncertain, unread, unknown_stop])
  end

  # A note edited out of shape, in its table, wrapper, or summary, is not a removed note.
  def test_an_unreadable_note_leaves_an_earlier_alert_untouched
    bodies = [[/^\| Stopped because \|.*\n/, ''], ["<details>\n<summary>WIP", "<details open>\n<summary>WIP"],
              ['<summary>WIP Details<', '<summary><b>WIP details</b><'],
              ["<details>\n<summary>WIP Details</summary>", "### WIP Details\n<details>\n<summary>\nNote\n</summary>"]]
    damaged = bodies.map do |from, to|
      pull(body: HandoffFixtures.description(RUNNING).sub(from, to), comments: marker)
    end

    assert_empty posts(damaged)
  end

  def test_pull_requests_with_nothing_to_write_get_no_post
    assert_empty posts([pull(cross_repository: true), pull(body: 'Plain body.'),
                        pull(committed: '2026-12-09T01:00:00Z'), pull(edited: '2026-12-09T02:00:00Z', editor: 'Bot')])
  end

  # On a PR the check finds active, an unread page may hold this account's alert, so the poster's own listing decides.
  def test_an_incomplete_history_on_an_active_pull_request_reaches_the_poster_to_clear
    unread = pull(committed: '2026-12-09T01:00:00Z').merge('commentsIncomplete' => true)

    assert_equal([[1528, nil]], posts([unread]).map { it.first(2) })
  end

  # Alerts are conversation comments, so an unread review thread cannot hide one and needs no clearance lookup.
  def test_an_unread_review_thread_alone_sends_no_post
    active = pull(committed: '2026-12-09T01:00:00Z').merge('reviewsIncomplete' => true)

    assert_empty posts([active])
  end

  # The publisher looks only in the conversation, so a marker quoted in a review thread sends no lookup.
  def test_a_marker_in_a_review_thread_sends_no_post
    quoted = alert_comment('Quoted.', '2026-12-08T12:00:00Z').merge('outsideConversation' => true)

    assert_empty posts([pull(committed: '2026-12-09T01:00:00Z', comments: [quoted])])
  end

  def test_the_alert_text_is_the_same_on_a_later_run
    first, = posts([pull])
    later, = posts([pull], now: NOW + 3600)

    assert_equal first[1], later[1]
  end

  def test_a_failed_post_is_reported_and_the_rest_still_post
    posted = []
    poster = lambda do |number, *|
      raise Shaka::Error, "busy\nretry" if number == 1

      posted << number
    end
    result = scan([pull(number: 1), pull(number: 2)], poster:)

    assert_equal [2], posted
    assert_equal [{ 'number' => 1, 'error' => 'busy retry' }], result.fetch('post_errors')
  end

  private

  def marker = [alert_comment('Stalled.', '2026-12-08T12:00:00Z')]

  def posts(pulls, now: NOW)
    posted = []
    scan(pulls, now:, poster: ->(*args) { posted << args })
    posted
  end
end
