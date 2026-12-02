# frozen_string_literal: true

require_relative 'finish_check_fixture'

# Bodies and failures FinishCheck meets on real PRs.
class FinishCheckInputsTest < Minitest::Test
  include FinishCheckFixture

  def test_a_skip_line_or_exemption_passes_even_when_checkpoints_cannot_be_read
    [pull_data(body: 'Shaka: skip — outage'), pull_data(author: 'dependabot[bot]', body: '')].each do |pull|
      github = FakeGitHub.new(pull:, comments: [], fail_comments: true)
      assert_equal 'success', Shaka::FinishCheck.new(github).call['state']
    end
  end

  def test_a_body_saved_with_windows_line_endings_still_counts
    # A description that archived its usage carries a second opening marker behind the guard.
    archived = Shaka::Publishing.with_archive_guard(REGION)
    region, = check(comments: [checkpoint], body: archived.gsub("\n", "\r\n"))
    skip, = check(comments: [], body: "Text\r\nShaka: skip — outage\r\nMore")

    assert_equal 'success', region['state']
    assert_equal 'Skipped: outage', skip['description']
  end

  def test_a_long_failure_shortens_the_reason_but_keeps_the_whole_prompt
    url = "https://github.com/#{'o' * 10}/#{'r' * 10}/pull/12345"
    pull = Shaka::FinishCheck::Pull.new(url:, author: 'dev', head: HEAD, same_repository: false, open: true,
                                        body: 'Shaka: skip — please')
    result = Shaka::FinishCheck.decide(pull, attested: { 'head' => HEAD, 'state' => 'not_completed' })

    assert_operator result['description'].length, :<=, 140
    assert result['description'].end_with?("… Run /shaka Finish #{url}"), result['description']
    assert_equal 'Checkpoint not completed and no Shaka description for aaaaaaa. Skip line ignored: the author ' \
                 "cannot write here. Run /shaka Finish #{url}", result['detail']
    assert result['description'].start_with?('Checkpoint not completed and no Shaka description')
  end

  def test_an_unchanged_result_is_not_written_again
    github = FakeGitHub.new(pull: pull_data, comments: [checkpoint])
    check = Shaka::FinishCheck.new(github)

    assert check.call(publish: true)['published']
    refute check.call(publish: true)['published']
    assert_equal 1, github.statuses.length
  end

  def test_a_closed_pr_writes_nothing
    github = FakeGitHub.new(pull: pull_data(state: 'closed', body: ''), comments: [])

    assert_equal 'closed', Shaka::FinishCheck.new(github).call(publish: true)['basis']
    assert_empty github.statuses
  end

  def test_a_url_too_long_for_the_status_falls_back_to_a_short_prompt
    url = "https://github.com/#{'o' * 39}/#{'r' * 100}/pull/1"
    pull = Shaka::FinishCheck::Pull.new(url:, author: 'dev', head: HEAD, same_repository: true, open: true, body: '')
    result = Shaka::FinishCheck.decide(pull, attested: nil)

    assert result['description'].end_with?(' Run /shaka Finish on this PR.'), result['description']
    assert result['detail'].end_with?("Run /shaka Finish #{url}")
  end

  def test_a_failed_pr_read_marks_the_event_head_with_an_error
    github = FakeGitHub.new(pull: nil, comments: [])

    assert_raises(Shaka::Error) { Shaka::FinishCheck.new(github).call(publish: true, head: HEAD) }
    path, fields = github.statuses.fetch(0)
    assert_equal ["repos/owner/repo/statuses/#{HEAD}", 'error'], [path, fields[:state]]
  end

  def test_a_failed_status_lookup_still_writes_a_changed_result
    github = FakeGitHub.new(pull: pull_data(body: ''), comments: [])
    github.fail_statuses = true

    assert Shaka::FinishCheck.new(github).call(publish: true)['published']
    assert_equal 'failure', github.statuses.fetch(0).last[:state]
  end

  def test_a_failed_permission_lookup_is_an_error_not_a_guess
    github = FakeGitHub.new(pull: pull_data, comments: [checkpoint])
    github.fail_permission = true

    assert_equal 'error', Shaka::FinishCheck.new(github).call['state']
  end

  def test_exemptions_and_listed_users_never_wait_on_the_permission_lookup
    exempt = FakeGitHub.new(pull: pull_data(author: 'dependabot[bot]', body: ''), comments: [])
    listed = FakeGitHub.new(pull: pull_data, comments: [checkpoint(author: 'maintainer')])
    [exempt, listed].each { it.fail_permission = true }

    assert_equal(%w[success success], [exempt, listed].map { Shaka::FinishCheck.new(it).call['state'] })
  end

  def test_a_listed_finish_with_a_skip_line_never_waits_on_the_permission_lookup
    github = FakeGitHub.new(pull: pull_data(body: "#{REGION}Shaka: skip — later"),
                            comments: [checkpoint(author: 'maintainer')])
    github.fail_permission = true

    assert_equal 'success', Shaka::FinishCheck.new(github).call['state']
  end

  def test_the_authors_newer_blocked_checkpoint_overrides_a_listed_users_older_ready_one
    comments = [checkpoint(author: 'maintainer', id: 1), checkpoint('blocked', author: 'dev', id: 2)]
    newer_blocked, = check(comments:)
    newer_ready, = check(comments: [checkpoint('blocked', author: 'dev', id: 1),
                                    checkpoint(author: 'maintainer', id: 2)])

    assert_equal %w[failure success], [newer_blocked['state'], newer_ready['state']]
  end

  def test_an_app_bot_author_needs_a_listed_users_checkpoint
    own, = check(comments: [checkpoint(author: 'cursor[bot]')], author: 'cursor[bot]')
    listed, = check(comments: [checkpoint(author: 'maintainer')], author: 'cursor[bot]')

    assert_equal %w[failure success], [own['state'], listed['state']]
  end

  def test_an_intermediate_url_keeps_every_missing_item_in_the_status
    url = "https://github.com/#{'o' * 25}/#{'r' * 25}/pull/1"
    pull = Shaka::FinishCheck::Pull.new(url:, author: 'dev', head: HEAD, same_repository: true, open: true, body: '')
    result = Shaka::FinishCheck.decide(pull, attested: { 'head' => 'c' * 40, 'state' => 'ready' })

    assert result['description'].start_with?('Stale checkpoint from ccccccc and no Shaka description for aaaaaaa.'),
           result['description']
  end

  def test_one_failed_status_write_is_retried
    github = FakeGitHub.new(pull: pull_data(body: ''), comments: [])
    github.failing_posts = 1

    Shaka::FinishCheck.new(github).call(publish: true)
    assert_equal 'failure', github.statuses.fetch(0).last[:state]
  end
end
