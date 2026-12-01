# frozen_string_literal: true

require_relative 'cli_description_decisions_test'
require_relative 'agent_time_fixture'
require 'shaka/publication/timeline_steps'
require 'shaka/publication/throughput_stats'

# Shared helpers for CLI description timings tests.
module CliDescriptionTimingsRun
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun
  include AntigravityAgentTimeFixture

  COMMAND = CliDescriptionDecisionsTest::COMMAND
  ROOT = CliDescriptionDecisionsTest::ROOT
  SUMMARY = 'Timings sit beside usage.'
  HEAD = 'a' * 40
  CLEAR_HOSTS = Shaka::PublisherAttribution::HOST_VARIABLES.to_h { |key| [key, nil] }.freeze
  ANTIGRAVITY_REDACTED = /SENSITIVE|#{Regexp.escape(AntigravityAgentTimeFixture::CONVERSATION)}/

  def description_content
    super.merge('task_started_at' => @task_started_at,
                'details' => [{ 'summary' => 'Capture limits', 'body' => 'Fixture capture evidence.' }])
  end

  private

  def publish_timings(env = {})
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: [], env: block_given? ? yield(dir) : env)
        assert_predicate status, :success?, error
        File.read(File.join(dir, 'published.md'))
      end
    end
  end

  # A Claude Code session whose transcript the description reads.
  def session_env(dir)
    write_transcript(dir, claude_records)
    CLEAR_HOSTS.merge('CLAUDE_CODE_SESSION_ID' => SESSION, 'CLAUDE_CONFIG_DIR' => dir)
  end

  # An Antigravity session whose transcript the description reads.
  def antigravity_session_env(dir)
    write_antigravity_transcript(dir, antigravity_records)
    CLEAR_HOSTS.merge('ANTIGRAVITY_CONVERSATION_ID' => CONVERSATION, 'ANTIGRAVITY_APP_DATA_DIR' => dir)
  end

  def fake_gh = DESCRIPTION_GH
end

# The published description carries the timings the helper read from the label timeline.
class CliDescriptionTimingsTest < Minitest::Test
  include CliDescriptionTimingsRun

  def test_description_shows_the_timings_read_from_the_label_timeline
    published = publish_timings
    assert_includes published, '<summary>Timings · 10m between checkpoints ·'
    assert_match(/\| Waiting on a person: answer \| 2026-10-18 08:10 \| [^|]+ \(resumed\) \|/, published)
  end

  def test_description_counts_only_managed_qa_waits
    env = { 'PR_TIMELINE_LABEL' => 'awaiting-qa' }
    refute_includes publish_timings(env), 'Waiting on a person: QA'

    flagged = { 'PR_TIMELINE_LABEL' => 'awaiting-qa,qa-required,awaiting-qa', 'PR_QA_HISTORY' => '1' }
    assert_match(/Waiting on a person: QA \| 2026-10-18 08:12/, publish_timings(flagged))
  end

  def test_description_lists_logged_steps_and_keeps_the_carried_ones
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: [], env: steps_env(dir))

        assert_predicate status, :success?, error
        published = File.read(File.join(dir, 'published.md'))
        assert_includes published, '**Measured steps:** Validation 13m (1 run) · Local review 58s (1 run)'
        assert_equal 2, Shaka::TimelineSteps.carried(published).size
      end
    end
  end

  def test_description_counts_work_before_the_first_commit_and_validation
    @task_started_at = '2026-10-18T07:00:00Z'
    assert_includes publish_timings { |dir| steps_env(dir) }, '**Before first recorded validation:** 1h 5m'
  end

  def test_publication_groups_metadata_but_leaves_change_evidence_and_cost_visible
    assert_metrics_layout(publish_timings)
  end

  def test_a_saved_start_after_pr_opening_is_discarded
    @task_started_at = '2026-10-18T07:00:00Z'
    earlier_body = publish_timings.gsub("\n", "\r\n")
    assert_equal Time.iso8601(@task_started_at), Shaka::TaskTiming.read(earlier_body, Time.now.utc)['task_started_at']
    @task_started_at = nil
    refreshed = publish_timings('EXISTING_BODY' => earlier_body, 'PR_TIMELINE_OPENED' => '2026-10-18T06:30:00Z')
    assert_nil Shaka::ThroughputStats.read(refreshed)['t0']
  end

  private

  def assert_metrics_layout(published)
    before, metrics = published.split("<details>\n<summary>🤙 Shaka details</summary>", 2)
    refute_nil metrics, 'one disclosure should group Shaka metadata'
    assert_includes before, '**Estimated token costs:** UNKNOWN'
    assert_includes before, '<summary>Capture limits</summary>'
    ['Execution details', 'Skills used', 'Usage and cost', 'Timings', 'Shaka settings'].each do |title|
      assert_includes metrics, "<summary>#{title}"
    end
  end

  # This machine logged a review of the pull request's commit.
  def steps_env(dir)
    log = File.join(dir, 'calls.jsonl')
    review = { 'at' => '2026-10-18T08:20:00Z', 'command' => 'review run', 'head' => HEAD, 'provider' => 'openai',
               'exit' => 0, 'duration_ms' => 58_000 }
    File.write(log, "#{JSON.generate(review)}\n")
    commit = { 'oid' => HEAD, 'committedDate' => '2026-10-18T07:50:00Z', 'tree' => { 'oid' => 'b' * 40 } }
    { 'SHAKA_CALL_LOG' => log, 'PR_COMMITS' => JSON.generate([{ 'commit' => commit }]),
      'EXISTING_BODY' => carried_body }
  end

  # An earlier update, from another session, recorded a validation run.
  def carried_body
    step = { 'id' => 'c' * 16, 'command' => 'evidence run', 'check' => 'validate', 'at' => '2026-10-18T08:05:00Z',
             'duration_ms' => 805_000, 'exit' => 0, 'machine' => 'm1' }
    "<!-- shaka:begin -->\n#{Shaka::TimelineSteps.hidden([step])}\n<!-- shaka:end -->\n"
  end
end

# The CLI reads the running session's transcript and passes its totals to publication.
class CliDescriptionAgentTimeTest < Minitest::Test
  include CliDescriptionTimingsRun

  def test_description_publishes_the_running_sessions_agent_time
    @task_started_at = '2026-10-18T07:00:00Z'
    assert_includes publish_timings { |dir| session_env(dir) }, '**Agent time:** 10m working in 1 session'
  end

  def test_description_publishes_the_running_antigravity_sessions_agent_time
    @task_started_at = '2026-10-18T07:00:00Z'
    published = publish_timings { |dir| antigravity_session_env(dir) }
    assert_includes published, '**Agent time:** 10m working in 1 session'
    assert_equal(['Antigravity'], Shaka::AgentTime.read(published).map { |entry| entry['host'] })
    refute_match ANTIGRAVITY_REDACTED, published
  end

  def test_description_omits_fresh_timing_when_host_markers_are_mixed
    @task_started_at = '2026-10-18T07:00:00Z'
    published = publish_timings { |dir| session_env(dir).merge(antigravity_session_env(dir).compact) }
    assert_empty Shaka::AgentTime.read(published)
    refute_includes published, '**Agent time:**'
  end
end
