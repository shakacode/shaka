# frozen_string_literal: true

require_relative 'stalls_helper'
require 'open3'

# `shaka stalls` reads every page of open PRs and keeps one alert comment on each stalled PR.
class StallsCommandTest < Minitest::Test
  include StallsHelper

  Status = Struct.new(:success?)

  def test_the_poster_gets_alert_text_for_a_stalled_pull_request
    (number, alert, cleared), = posts([pull])

    assert_equal 1528, number
    assert_includes alert, "WIP Details lists unfinished work: #{RUNNING['unfinished_work']}"
    assert_includes alert, LAST_EDIT
    assert_includes cleared, 'no longer flagged'
  end

  # The poster clears only an alert its own account posted, so a PR showing a marker reaches it with no alert.
  def test_a_pull_request_showing_an_alert_marker_reaches_the_poster_to_clear_it
    marker = [alert_comment('Stalled.', '2026-12-08T12:00:00Z')]
    recovered = pull(number: 9, committed: '2026-12-09T01:00:00Z', comments: marker)
    waiting = pull(number: 10, wip: RUNNING.merge('stopped_because' => 'awaiting merge approval'), comments: marker)

    assert_equal([[9, nil], [10, nil]], posts([recovered, waiting]).map { it.first(2) })
  end

  def test_pull_requests_with_nothing_to_write_get_no_post
    assert_empty posts([pull(cross_repository: true), pull(body: 'Plain body.'),
                        pull(committed: '2026-12-09T01:00:00Z'), pull(edited: '2026-12-09T02:00:00Z', editor: 'Bot')])
  end

  def test_a_stall_the_hidden_activity_could_explain_gets_no_alert
    assert_empty posts([pull(edited: '2026-12-09T02:00:00Z', editor: 'Bot')])
  end

  # An agent comment edited recently can sit behind 100 newer comments; the reader fetches them all.
  def test_the_command_reads_older_comments_before_judging
    agent = comment("<!-- shaka:usage-journal:v2 -->\nUpdated.", '2026-12-07T02:00:00Z')
    agent['lastEditedAt'] = '2026-12-09T01:30:00Z'
    newest = pull(comments: [comment('Ordinary.', '2026-12-09T02:00:00Z')])
    newest['comments']['pageInfo'] = { 'hasPreviousPage' => true, 'startCursor' => 'p1' }
    older = { 'pageInfo' => { 'hasPreviousPage' => false }, 'nodes' => [agent] }
    runner = queued_runner([{ 'repository' => { 'pullRequests' => page([newest]) } },
                            { 'repository' => { 'pullRequest' => { 'comments' => older } } }])
    permissions = ->(*) { { 'justin808' => 'write' } }
    out, = capture_io { Shaka::Stalls::Command.run(%w[shakacode/shaka], runner:, now: NOW, permissions:) }

    assert_empty JSON.parse(out).fetch('stalled')
  end

  # A lookup that fails, such as one past the writer check's confirmation cap, must not stop the scan.
  def test_a_failed_permission_lookup_leaves_commenters_unverified
    failing = Struct.new(:github) do
      def permissions(*) = raise(Shaka::Error, 'Repository writer evidence exceeds 100 confirmations.')
    end
    agent = pull(comments: [comment("<!-- shaka:reply:x -->\nWorking.", '2026-12-09T01:30:00Z')])
    result = Shaka::Stalls::Command.repository_permissions('shakacode/shaka', [agent], writers: failing)

    assert_equal({ 'justin808' => 'unavailable' }, result)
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

  def test_the_command_reads_every_page_and_prints_the_stalled_pull_requests
    cursors = []
    runner = paged_runner([page([pull(number: 1)], next_cursor: 'c1'), page([pull(number: 2)])], cursors)
    out, = capture_io { assert_equal 0, Shaka::Stalls::Command.run(%w[shakacode/shaka], runner:, now: NOW) }

    assert_equal [nil, 'c1'], cursors
    assert_equal([1, 2], JSON.parse(out).fetch('stalled').map { it['number'] })
  end

  def test_the_command_refuses_a_bad_threshold
    _, err = capture_io { assert_equal 1, Shaka::Stalls::Command.run(%w[owner/repo --quiet-hours 0]) }

    assert_includes err, 'positive'
  end

  def test_the_helper_dispatches_stalls
    output, status = Open3.capture2e(*SHAKA_COMMAND, 'stalls', '--help', chdir: File.expand_path('..', __dir__))

    assert_predicate status, :success?, output
    assert_includes output, 'Usage: shaka stalls OWNER/REPO'
  end

  private

  def posts(pulls, now: NOW)
    posted = []
    scan(pulls, now:, poster: ->(*args) { posted << args })
    posted
  end

  def queued_runner(responses)
    ->(*) { [JSON.generate('data' => responses.shift), '', Status.new(true)] }
  end

  def paged_runner(pages, cursors)
    lambda do |_argv, input|
      cursors << JSON.parse(input).dig('variables', 'after')
      [JSON.generate('data' => { 'repository' => { 'pullRequests' => pages.shift } }), '', Status.new(true)]
    end
  end

  def page(nodes, next_cursor: nil)
    { 'pageInfo' => { 'hasNextPage' => !next_cursor.nil?, 'endCursor' => next_cursor }, 'nodes' => nodes }
  end
end
