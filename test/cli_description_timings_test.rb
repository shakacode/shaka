# frozen_string_literal: true

require_relative 'cli_description_decisions_test'
require_relative 'agent_time_fixture'
require 'shaka/publication/task_timing'
require 'shaka/publication/timeline_steps'
require 'shaka/publication/throughput_stats'
require 'shaka/github/timings_comment'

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
                'details' => [{ 'summary' => 'Capture limits', 'body' => 'Fixture capture evidence.' }],
                **(@summary ? { 'summary' => @summary } : {}))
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

  def test_description_lists_logged_steps_and_keeps_the_carried_ones
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _output, error, status = run_description(dir, root:, decisions: [], env: steps_env(dir))

        assert_predicate status, :success?, error
        published = File.read(File.join(dir, 'published.md'))
        assert_includes published, '**Measured steps:** Validation 13m (1 run) · Local review 58s (1 run on 1 commit)'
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

# Runs the description with the fake GitHub that keeps a timings comment.
module CliTimingsCommentRun
  include CliDescriptionTimingsRun

  POSTED = 'https://github.com/owner/repo/pull/1#issuecomment-77'
  MARK = Shaka::TimingsComment::TIMINGS_MARK

  private

  def publish_with_comment(env = {})
    in_description_run do |dir, root|
      output, error, status = run_description(dir, root:, decisions: [], env: { 'TIMINGS_COMMENT' => '1' }.merge(env))
      assert_predicate status, :success?, error
      [File.read(File.join(dir, 'published.md')), written(dir), JSON.parse(output)]
    end
  end

  def attempt_with_comment(env, decisions: [])
    in_description_run do |dir, root|
      _output, _error, status = run_description(dir, root:, decisions:, env: { 'TIMINGS_COMMENT' => '1' }.merge(env))
      [status, written(dir)]
    end
  end

  def in_description_run
    with_repository do |root|
      commit(root)
      Dir.mktmpdir { |dir| yield dir, root }
    end
  end

  def written(dir)
    %w[timings-posted.md timings.md gh-log].to_h do |name|
      path = File.join(dir, name)
      [name, File.exist?(path) ? File.read(path) : nil]
    end
  end

  def own(id)
    { 'id' => id, 'html_url' => "https://github.com/owner/repo/pull/1#issuecomment-#{id}",
      'user' => { 'login' => 'agent' }, 'body' => "#{MARK}\n🤖 earlier" }
  end

  def assert_timings_comment(body)
    assert body.start_with?("#{MARK}\n🤖 "), body
    assert_match(/^<!-- shaka:timings-rendered \S+ -->$/, body)
    assert_includes body, '## Timings · 1'
    assert_includes body, '**Totals:**'
    assert_match(/^\*\*Time:\*\* /, body)
    refute_includes body, '<!-- timeline-steps', 'carried data stays in the description'
  end
end

# The description links one timings comment that the helper posts once and edits on every later update.
class CliDescriptionTimingsCommentTest < Minitest::Test
  include CliTimingsCommentRun

  def test_first_update_posts_the_comment_then_links_it
    published, files, output = publish_with_comment

    assert_includes published, "[Timings](#{POSTED})"
    assert_match(/^\*\*Time:\*\* .+ · local checks .+ · waiting on a person .+ · agent ~/, published)
    assert_includes published, "Read every timing in [the timings comment](#{POSTED})."
    refute_includes published, '**Totals:**'
    assert_includes published, '<!-- shaka:stats '
    assert_timings_comment(files['timings-posted.md'])
    assert_timings_comment(files['timings.md'])
    assert_equal 2, files['gh-log'].scan('/pulls/1", "--method", "PATCH"').size
    assert_equal({ 'id' => 77, 'html_url' => POSTED, 'updated' => true, 'linked' => true }, output['timings_comment'])
  end

  def test_later_updates_edit_the_oldest_own_comment
    comments = [own(91), own(40), { 'id' => 12, 'user' => { 'login' => 'someone' }, 'body' => "#{MARK}\nNot ours" }]
    published, files, = publish_with_comment('PR_COMMENTS' => JSON.generate(comments))

    assert_includes published, '[Timings](https://github.com/owner/repo/pull/1#issuecomment-40)'
    assert_nil files['timings-posted.md']
    assert_equal 1, files['gh-log'].scan('/pulls/1", "--method", "PATCH"').size
    assert_timings_comment(files['timings.md'])
  end

  def test_sessions_that_post_at_once_link_the_oldest_comment
    published, files, = publish_with_comment('PR_COMMENTS_AFTER_POST' => JSON.generate([own(70), own(77)]))

    assert_includes published, '[Timings](https://github.com/owner/repo/pull/1#issuecomment-70)'
    assert_timings_comment(files['timings.md'])
  end

  def test_an_older_update_leaves_newer_timings_in_place
    later = own(40).merge('body' => "#{MARK}\n🤖 later\n\n<!-- shaka:timings-rendered 2999-01-01T00:00:00.000Z -->")
    _published, files, output = publish_with_comment('PR_COMMENTS' => JSON.generate([later]))

    assert_nil files['timings.md']
    assert_equal Shaka::TimingsComment::Run::NEWER, output.dig('timings_comment', 'skipped')
  end

  def test_a_failed_edit_puts_every_timing_back_in_the_description
    published, files, output = publish_with_comment('TIMINGS_COMMENT' => 'refuse-edit')

    assert_includes published, '**Totals:**'
    refute_includes published, '[Timings]('
    assert_nil files['timings.md']
    refute output.dig('timings_comment', 'linked')
    assert_includes output.dig('timings_comment', 'error'), 'issues/comments/77'
  end

  def test_a_newer_description_or_revision_is_never_replaced_to_add_the_link
    [{ 'NEWER_BODY' => "<!-- shaka:begin -->\nnewer\n<!-- shaka:end -->" }, { 'NEWER_HEAD' => '1' }].each do |env|
      _published, files, output = publish_with_comment(env)
      assert_equal 1, files['gh-log'].scan('/pulls/1", "--method", "PATCH"').size
      assert_equal Shaka::TimingsComment::Run::REPLACED, output.dig('timings_comment', 'error')
    end
  end

  def test_a_pull_request_that_changes_before_the_second_publish_is_left_alone
    _published, files, output = publish_with_comment('MOVING_UPDATED_AT' => '1')

    assert_equal 1, files['gh-log'].scan('/pulls/1", "--method", "PATCH"').size
    assert_equal Shaka::TimingsComment::Run::REPLACED, output.dig('timings_comment', 'error')
  end

  def test_a_refused_restore_reports_the_link_the_description_still_carries
    published, _files, output = publish_with_comment('TIMINGS_COMMENT' => 'refuse-edit',
                                                     'REFUSE_DESCRIPTION_FROM' => '3')

    assert_includes published, "[Timings](#{POSTED})"
    assert output.dig('timings_comment', 'linked')
    assert_includes output.dig('timings_comment', 'error'), 'pulls/1'
  end

  def test_a_comment_unreadable_right_after_its_post_leaves_every_timing_inline
    published, files, output = publish_with_comment('TIMINGS_COMMENT' => 'refuse-read')

    assert_includes published, '**Totals:**'
    refute_includes published, '[Timings]('
    assert files['timings-posted.md']
    refute output.dig('timings_comment', 'linked')
  end

  def test_refused_updates_post_no_comment
    decided = "<!-- shaka:decisions -->\n## Decisions to make\n\n- Which base?\n"
    [[{ 'EXISTING_BODY' => decided }, false], [{ 'REFUSE_DESCRIPTION' => '1' }, []]].each do |env, decisions|
      status, files = attempt_with_comment(env, decisions:)
      refute_predicate status, :success?
      assert_nil files['timings-posted.md']
    end
  end

  def test_a_comment_that_cannot_be_found_or_read_is_neither_linked_nor_posted
    [{ 'TIMINGS_COMMENT' => 'refuse-viewer' },
     { 'TIMINGS_COMMENT' => 'refuse-read', 'PR_COMMENTS' => JSON.generate([own(40)]) }].each do |env|
      published, files, = publish_with_comment(env)
      assert_includes published, '**Totals:**'
      refute_includes published, '[Timings]('
      assert_nil files['timings-posted.md']
    end
  end

  def test_invalid_input_posts_no_comment
    @summary = ''
    status, files = attempt_with_comment({})

    refute_predicate status, :success?
    assert_nil files['timings-posted.md']
  end

  def test_the_comment_is_filled_before_later_steps_can_fail
    status, files = attempt_with_comment({ 'REFUSE_LABEL' => '1' }, decisions: true)

    refute_predicate status, :success?
    assert_timings_comment(files['timings.md'])
  end

  def test_without_a_timings_comment_the_description_keeps_every_timing
    published = publish_timings

    assert_includes published, '**Totals:**'
    refute_includes published, '[Timings]('
    refute_includes published, '**Time:**'
  end
end
