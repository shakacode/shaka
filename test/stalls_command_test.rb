# frozen_string_literal: true

require_relative 'stalls_helper'
require 'open3'

# `shaka stalls` reads every page of open PRs and keeps one alert comment on each stalled PR.
class StallsCommandTest < Minitest::Test
  include StallsHelper

  Status = Struct.new(:success?)

  def test_post_writes_the_alert_and_clears_a_recovered_one
    recovered = pull(number: 9, committed: '2026-12-09T01:00:00Z',
                     comments: [alert_comment('Stalled.', '2026-12-08T12:00:00Z')])
    (stalled, alert), (cleared, text) = posts([pull, recovered])

    assert_equal [1528, 9], [stalled, cleared]
    assert_includes alert, "unpushed local work (#{RUNNING['unfinished_work']})"
    assert_includes alert, LAST_EDIT
    assert_includes text, 'no longer stalled'
  end

  def test_an_alert_clears_once_the_agent_hands_off_to_a_person
    waiting = pull(wip: RUNNING.merge('stopped_because' => 'awaiting merge approval'),
                   comments: [alert_comment('Stalled.', '2026-12-08T12:00:00Z')])

    assert_equal [1528], posts([waiting]).map(&:first)
  end

  def test_a_cleared_alert_is_not_rewritten
    cleared = alert_comment(Shaka::Stalls::Alert.cleared(NOW), '2026-12-08T12:00:00Z')

    assert_empty posts([pull(committed: '2026-12-09T01:00:00Z', comments: [cleared])])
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

  def posts(pulls)
    posted = []
    scan(pulls, poster: ->(number, body) { posted << [number, body] })
    posted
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
