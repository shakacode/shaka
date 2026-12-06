# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'agent_time_fixture'
require 'shaka/github'
require 'shaka/publication/timings_details'

# Each wait on a person keeps its start and end, not only the total, so a later chart can place it.
class AgentTimeIntervalsTest < Minitest::Test
  include AgentTimeFixture

  def test_questions_and_gaps_before_a_persons_reply_keep_their_times
    entry = summarize(two_questions_then_a_reply)

    # The two overlapping questions are one wait.
    assert_equal [[[at('10:00:30'), at('10:02:00')]], [[at('10:03:00'), at('10:30:00')]], 90_000, 27 * 60_000],
                 entry.values_at('waits', 'between_turns', 'waiting_ms', 'between_turns_ms')
  end

  def test_a_host_wake_leaves_no_gap_and_a_sub_second_wait_counts_only_in_the_total
    records = [user('10:00:00', 'Go'), tool_use('10:00:00.2', 'q', 'AskUserQuestion'), result('10:00:00.7', 'q'),
               assistant('10:01:00', 'end_turn'), user('10:50:00', '<task-notification>done</task-notification>'),
               assistant('10:51:00', 'end_turn')]

    entry = summarize(records)

    assert_equal [[], [], 500], entry.values_at('waits', 'between_turns', 'waiting_ms')
  end

  def test_only_the_newest_gaps_are_kept_and_the_total_covers_all_of_them
    entry = summarize(replies_every_two_minutes(25))
    kept = entry['between_turns']

    assert_equal [Shaka::AgentTime::MAX_INTERVALS, [at('10:08:30'), at('10:10:00')], [at('10:46:30'), at('10:48:00')],
                  24 * 90_000], [kept.size, kept.first, kept.last, entry['between_turns_ms']]
  end

  # A transcript can hold a record written out of order, so the oldest interval may arrive last.
  def test_the_oldest_interval_is_dropped_whatever_order_it_arrives_in
    times = (1..20).map { |minute| [START + (minute * 60), START + (minute * 60) + 30] } << [START, START + 30]

    kept = Shaka::AgentTime.intervals(times)

    assert_equal [Shaka::AgentTime::MAX_INTERVALS, at('10:01:00')], [kept.size, kept.first.first]
  end

  def test_a_fresh_session_reads_back_unchanged_from_the_hidden_line
    entry = summarize(claude_records).merge('id' => 'a' * 16, 'host' => 'Claude Code')

    assert_equal [entry], Shaka::AgentTime.read(body([entry]))
  end

  def test_a_session_recorded_before_intervals_reads_back_without_them
    assert_equal [carried_session], Shaka::AgentTime.read(body([carried_session]))
  end

  def test_malformed_intervals_are_dropped_and_the_session_kept
    good = [at('10:00:00'), at('10:05:00')]
    entry = carried_session.merge('waits' => [*malformed(*good), good], 'between_turns' => 'not a list')

    assert_equal [carried_session.merge('waits' => [good])], Shaka::AgentTime.read(body([entry]))
  end

  def test_a_carried_list_over_the_cap_keeps_its_newest_intervals_in_order
    stamps = (0...30).map { |minute| [at(format('10:%02d:00', minute)), at(format('10:%02d:30', minute))] }
    entry = carried_session.merge('between_turns' => stamps.reverse)

    kept = Shaka::AgentTime.read(body([entry])).first['between_turns']

    assert_equal stamps.last(Shaka::AgentTime::MAX_INTERVALS), kept
  end

  # A real update writes the running session's intervals into the hidden line and changes no visible text.
  def test_an_update_records_intervals_in_the_hidden_line_only
    updated = updated_timeline
    with, without = [updated, without_intervals(updated)].map { |line| Shaka::TimingsDetails.new(line).detail['body'] }

    assert_equal [[at('10:04:00'), at('10:05:00')]], Shaka::AgentTime.read(region(with)).last['waits']
    assert_equal visible(without), visible(with)
  end

  private

  def two_questions_then_a_reply
    [user('10:00:00', 'First'), tool_use('10:00:30', 'q1', 'AskUserQuestion'),
     tool_use('10:01:00', 'q2', 'AskUserQuestion'), result('10:01:30', 'q1'), result('10:02:00', 'q2'),
     assistant('10:03:00', 'end_turn'), user('10:30:00', 'Second'), assistant('10:31:00', 'end_turn')]
  end

  def replies_every_two_minutes(count)
    (0...count).flat_map do |index|
      [user(format('10:%02d:00', index * 2), 'Next'), assistant(format('10:%02d:30', index * 2), 'end_turn')]
    end
  end

  # Reversed, empty, offset, fractional, impossible-date, one-ended, non-string, and non-list intervals.
  def malformed(from, to)
    [[to, from], [from, from], ['2026-11-08T10:00:00+00:00', to], ['2026-11-08T10:00:00.5Z', to],
     ['2026-02-30T10:00:00Z', to], [from], [from, 1], 'x']
  end

  # The running session's transcript read into a timeline that already carries an older session.
  def updated_timeline
    Dir.mktmpdir do |home|
      write_transcript(home, claude_records)
      env = { 'CLAUDE_CODE_SESSION_ID' => SESSION, 'CLAUDE_CONFIG_DIR' => home }
      pull = same_repository_pull(body([carried_session]))
      timeline = { 'opened' => START, 'labels' => [], 'task_started_at' => START }
      Shaka::AgentTime.attach(Shaka::AgentTimeSession.attach(timeline, pull, env:), pull)
    end
  end

  def without_intervals(timeline)
    sessions = timeline['agent_time'].map { |entry| entry.except(*Shaka::AgentTime::INTERVALS) }
    timeline.merge('agent_time' => sessions)
  end

  def visible(text) = text.lines.grep_v(Shaka::AgentTime::HIDDEN).join
end

# Wait times give way first when a description would pass GitHub's length limit.
class AgentTimeFitTest < Minitest::Test
  include AgentTimeFixture

  # Stores the description in memory and records any comment written, such as a usage archive.
  class MemoryGitHub < Shaka::GitHub
    attr_reader :stored, :writes

    def initialize
      super('owner/repo', 42)
      repo = { 'repo' => { 'full_name' => repository } }
      @stored = { 'body' => '', 'head' => repo.merge('sha' => 'a' * 40), 'base' => repo.merge('sha' => 'b' * 40) }
      @writes = []
    end

    def api(path, method: 'GET', fields: {})
      return @stored.dup if method == 'GET'
      return @stored = @stored.merge('body' => fields.fetch(:body)) if method == 'PATCH'

      @writes << path
    end

    def markdown(_body) = '<p>Summary.</p>'
  end

  def test_an_update_near_the_limit_keeps_only_totals_and_writes_no_archive
    entry = session_with_waits
    stored, writes = publish(padded(entry, over: 100), 'A summary.')

    assert_equal [true, []], [stored.length <= Shaka::UsageArchive::LIMIT, writes]
    assert_equal [entry.except('waits', 'between_turns')], Shaka::AgentTime.read(stored)
  end

  def test_a_body_within_the_limit_or_without_waits_is_unchanged
    text = padded(session_with_waits, over: -300)
    assert_equal text, Shaka::AgentTimeFit.fit(text, Shaka::UsageArchive::LIMIT, authored: {})

    bare = region("<!-- #{'p' * 70_000} -->\n#{Shaka::AgentTime.hidden([carried_session])}")
    assert_equal bare, Shaka::AgentTimeFit.fit(bare, Shaka::UsageArchive::LIMIT, authored: {})
  end

  # Empty lists go too, so the line is never longer than a totals-only one.
  def test_empty_lists_are_left_out_near_the_limit
    entry = carried_session.merge('waits' => [], 'between_turns' => [])
    text = region("<!-- #{'p' * Shaka::UsageArchive::LIMIT} -->\n#{Shaka::AgentTime.hidden([entry])}")

    fitted = Shaka::AgentTimeFit.fit(text, text.length - 20, authored: {})

    assert_equal [true, [carried_session]], [fitted.length <= text.length - 20, Shaka::AgentTime.read(fitted)]
  end

  def test_a_quoted_copy_of_the_hidden_line_stays_as_written
    line = Shaka::AgentTime.hidden([session_with_waits])
    quote = "Example: `#{line}`\n"
    text = region("#{quote}<!-- #{'p' * Shaka::UsageArchive::LIMIT} -->\n#{line}")

    fitted = Shaka::AgentTimeFit.fit(text, text.length - 100, authored: {})

    assert_equal [quote, true], [fitted.lines[1], fitted.length <= text.length - 100]
  end

  def test_a_line_a_person_wrote_after_the_region_stays_as_written
    text = "#{region("<!-- #{'p' * Shaka::UsageArchive::LIMIT} -->")}\n#{Shaka::AgentTime.hidden([session_with_waits])}\n"

    assert_equal text, Shaka::AgentTimeFit.fit(text, Shaka::UsageArchive::LIMIT, authored: {})
  end

  # An example the author pasted ahead of the generated line stays as written; the generated line gives way.
  def test_an_example_the_author_wrote_stays_and_the_generated_line_fits
    example = "```\n#{Shaka::AgentTime.hidden([carried_session])}\n```"
    generated = session_with_waits.merge('id' => 'b' * 16)
    stored, writes = publish("#{example}\n#{padded(generated, over: 100)}", example)

    assert_equal [true, [], true], [stored.length <= Shaka::UsageArchive::LIMIT, writes, stored.include?(example)]
    assert_includes stored, Shaka::AgentTime.hidden([generated.except('waits', 'between_turns')])
  end

  # A usage-only refresh supplies no author content, so it cannot tell an example from the generated line.
  def test_without_the_authors_content_nothing_is_fitted
    text = region("<!-- #{'p' * Shaka::UsageArchive::LIMIT} -->\n#{Shaka::AgentTime.hidden([session_with_waits])}")

    assert_equal text, Shaka::AgentTimeFit.fit(text, Shaka::UsageArchive::LIMIT, authored: nil)
  end

  # Fitting keeps the sessions as rendered, even one that would not carry to the next update.
  def test_fitting_keeps_every_rendered_session
    fresh = carried_session.merge('id' => 'a' * 16, 'between_turns_ms' => 400 * 86_400_000, 'between_turns' => [])
    text = region("<!-- #{'p' * Shaka::UsageArchive::LIMIT} -->\n#{Shaka::AgentTime.hidden([carried_session, fresh])}")

    fitted = Shaka::AgentTimeFit.fit(text, text.length - 1, authored: {})

    assert_includes fitted, Shaka::AgentTime.hidden([carried_session, fresh.except('between_turns')])
  end

  private

  def publish(body, summary)
    github = MemoryGitHub.new
    github.description(body:, supplied: -> { { 'summary' => summary } })
    [github.stored['body'], github.writes]
  end

  def session_with_waits
    waits = (0...20).map { |minute| [at(format('10:%02d:00', minute)), at(format('10:%02d:30', minute))] }
    carried_session.merge('waiting_ms' => 600_000, 'waits' => waits, 'between_turns' => [])
  end

  # Hidden padding stands in for a long description without adding prose.
  def padded(entry, over:)
    line = Shaka::AgentTime.hidden([entry])
    "<!-- #{'p' * (Shaka::UsageArchive::LIMIT - line.length + over)} -->\n\n#{line}\n"
  end
end
