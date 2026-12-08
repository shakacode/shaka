# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/publication/agent_time'
require 'shaka/publication/task_timing'
require 'shaka/publication/timeline_steps'

# An update carries earlier timings from this account's timings comment, and from the description of a pull
# request whose comment does not carry them yet.
class TimingsCommentCarryTest < Minitest::Test
  REPOSITORY = 'owner/repo'
  NOW = Time.utc(2026, 10, 18, 9)
  START = '2026-10-18T07:00:00Z'
  LATER = '2026-10-18T07:30:00Z'

  def test_the_comment_is_read_instead_of_the_description
    comment = "<!-- shaka:timings -->\r\n#{lines('d' * 16, LATER)}"
    pull = pull(region(lines('c' * 16)), comment:)

    assert_equal ['d' * 16], step_ids(pull)
    assert_equal ['d' * 16], session_ids(pull)
    assert_equal Time.iso8601(LATER), started(pull)
  end

  # A comment posted before the hidden lines moved there carries none of them.
  def test_a_comment_without_the_hidden_lines_leaves_the_description_to_read
    pull = pull(region(lines('c' * 16)), comment: "<!-- shaka:timings -->\n## Timings · 1h")

    assert_equal ['c' * 16], step_ids(pull)
    assert_equal ['c' * 16], session_ids(pull)
    assert_equal Time.iso8601(START), started(pull)
  end

  # A fork's author can edit what it carries, so neither its comment nor its description counts.
  def test_a_fork_carries_nothing_from_its_comment
    pull = pull(region(lines('c' * 16)), comment: lines('d' * 16), head: 'someone/repo')

    assert_empty step_ids(pull)
    assert_empty session_ids(pull)
    assert_nil started(pull)
  end

  # Only the description's own region counts there; the comment is the helper's own, so all of it is read.
  def test_lines_outside_the_description_region_are_not_read
    pull = pull("#{lines('c' * 16)}\n#{region('')}")

    assert_empty step_ids(pull)
    assert_equal ['c' * 16], step_ids(pull.merge('shaka_timings_comment' => lines('c' * 16)))
  end

  private

  def lines(id, start = START)
    step = { 'id' => id, 'command' => 'evidence run', 'check' => 'validate', 'at' => '2026-10-18T08:05:00Z',
             'duration_ms' => 60_000, 'exit' => 0 }
    session = { 'id' => id, 'host' => 'Codex', 'active_ms' => 1000, 'model_ms' => 500, 'waiting_ms' => 0,
                'between_turns_ms' => 0, 'tools' => {} }
    [Shaka::TimelineSteps.hidden([step]), Shaka::TaskTiming.hidden('task_started_at' => Time.iso8601(start)),
     Shaka::AgentTime.hidden([session])].join("\n")
  end

  def region(text) = "<!-- shaka:begin -->\n#{text}\n<!-- shaka:end -->"

  def pull(body, comment: nil, head: REPOSITORY)
    { 'body' => body, 'shaka_timings_comment' => comment, 'head' => { 'repo' => { 'full_name' => head } },
      'base' => { 'repo' => { 'full_name' => REPOSITORY } } }.compact
  end

  def step_ids(pull)
    github = Struct.new(:repository).new(REPOSITORY)
    timeline = Shaka::TimelineSteps.attach({ 'commits' => [] }, github, pull, env: { 'SHAKA_CALL_LOG' => nil })
    timeline['steps'].map { it['id'] }
  end

  def session_ids(pull) = Shaka::AgentTime.attach({}, pull)['agent_time'].map { it['id'] }

  def started(pull) = Shaka::TaskTiming.attach({ 'opened' => NOW }, {}, pull, now: NOW)['task_started_at']
end
