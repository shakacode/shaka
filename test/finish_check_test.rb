# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'finish_check_fixture'

class FinishCheckTest < Minitest::Test
  include FinishCheckFixture

  def test_a_current_ready_checkpoint_and_description_region_pass
    result, github = check(comments: [checkpoint])

    assert_equal %w[success finished], result.values_at('state', 'basis')
    path, fields = github.statuses.fetch(0)
    assert_equal "repos/owner/repo/statuses/#{HEAD}", path
    assert_equal({ state: 'success', description: 'Shaka finished aaaaaaa.', context: 'shaka/evidence',
                   target_url: 'https://run' }, fields)
  end

  def test_a_checkpoint_for_an_earlier_head_fails_after_a_push
    result, = check(comments: [checkpoint(head: 'c' * 40)])

    assert_equal 'failure', result['state']
    assert_equal "Stale checkpoint from ccccccc for aaaaaaa. Run /shaka Finish #{URL}", result['description']
  end

  def test_a_blocked_or_unfinished_latest_checkpoint_fails
    %w[blocked not_completed].each do |state|
      result, = check(comments: [checkpoint, checkpoint(state, id: 2)])
      assert_equal 'failure', result['state'], state
      assert_includes result['description'], "Checkpoint #{state.tr('_', ' ')}"
    end
  end

  def test_an_untrusted_commenter_cannot_post_the_checkpoint
    result, = check(comments: [checkpoint(author: 'stranger')])

    assert_equal 'failure', result['state']
    assert_includes result['description'], 'No checkpoint'
  end

  def test_a_trusted_user_on_the_default_branch_may_finish_a_teammates_pr
    result, = check(comments: [checkpoint(author: 'maintainer')])

    assert_equal 'success', result['state']
  end

  def test_a_trusted_bot_cannot_post_the_checkpoint
    result, = check(comments: [checkpoint(author: 'claude[bot]')])

    assert_equal 'failure', result['state']
  end

  def test_a_missing_description_region_fails
    result, = check(comments: [checkpoint], body: 'Author text only')

    assert_equal 'failure', result['state']
    assert_equal ['No Shaka description'], result['missing']
    both, = check(comments: [], body: '')
    assert_equal "No checkpoint and no Shaka description for aaaaaaa. Run /shaka Finish #{URL}", both['description']
  end

  def test_the_override_line_passes_a_same_repository_pr_and_repeats_its_reason
    result, = check(comments: [], body: "Text\nShaka: skip — hotfix during outage\nMore")

    assert_equal %w[success override], result.values_at('state', 'basis')
    assert_equal 'Skipped: hotfix during outage', result['description']
    hyphen, = check(comments: [], body: 'Shaka: skip - docs typo')
    assert_equal 'Skipped: docs typo', hyphen['description']
  end

  def test_the_override_needs_a_whole_line_and_a_reason
    ['Shaka: skip — ', 'Please do not write Shaka: skip — reason here'].each do |body|
      result, = check(comments: [], body:)
      assert_equal 'failure', result['state'], body
    end
  end

  def test_a_fork_pr_ignores_the_override_and_its_authors_own_checkpoint
    result, = check(comments: [checkpoint], body: "#{REGION}Shaka: skip — trust me", fork: true)

    assert_equal 'failure', result['state']
    assert_match(/\ASkip line ignored: the author cannot write here\. No checkpoint for aaaaaaa\./,
                 result['description'])
    trusted, = check(comments: [checkpoint(author: 'maintainer')], body: REGION, fork: true)
    assert_equal 'success', trusted['state']
  end

  def test_a_read_only_author_on_a_branch_in_this_repository_counts_as_outside_input
    result, = check(comments: [checkpoint(author: 'reader')], author: 'reader', body: "#{REGION}Shaka: skip — mine")

    assert_equal 'failure', result['state']
    assert_match(/\ASkip line ignored: the author cannot write here\. No checkpoint/, result['description'])
  end

  def test_an_exempt_bot_pr_passes_with_its_reason
    result, = check(comments: [], author: 'dependabot[bot]', body: '')

    assert_equal %w[success exempt], result.values_at('state', 'basis')
    assert_equal 'Exempt: opened by dependabot[bot].', result['description']
    other, = check(comments: [], author: 'cursor[bot]', body: '')
    assert_equal 'failure', other['state']
  end

  def test_a_failed_read_replaces_an_earlier_status_with_an_error
    github = FakeGitHub.new(pull: pull_data, comments: [], fail_comments: true)
    result = Shaka::FinishCheck.new(github).call(publish: true)

    assert_equal 'error', result['state']
    assert_equal 'error', github.statuses.fetch(0).last[:state]
  end

  def test_descriptions_fit_githubs_limit
    pull = Shaka::FinishCheck::Pull.new(url: URL, author: 'dev', head: HEAD, same_repository: true, open: true,
                                        body: "Shaka: skip — #{'x' * 300}")

    assert_equal 140, Shaka::FinishCheck.decide(pull, attested: nil)['description'].length
  end
end
