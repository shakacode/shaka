# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/finish'

# A finish publishes Shaka's description region and checkpoint on a PR written without Shaka.
# These tests pin which steps a prompt makes due and where fix commits may go.
class FinishTest < Minitest::Test
  STATUS = Struct.new(:exitstatus) do
    def success? = exitstatus.zero?
  end
  HEAD = 'a' * 40
  BASE = 'b' * 40
  ISSUE = 'https://github.com/other/tracker/issues/3'
  PULL = { 'number' => 7, 'url' => 'https://github.com/acme/app/pull/7', 'state' => 'OPEN',
           'headRefName' => 'pi/fix-login', 'headRefOid' => HEAD, 'baseRefName' => 'main', 'baseRefOid' => BASE,
           'headRepository' => { 'name' => 'app' }, 'headRepositoryOwner' => { 'login' => 'acme' },
           'isCrossRepository' => false, 'maintainerCanModify' => false, 'labels' => [], 'changedFiles' => 1,
           'body' => 'Fixes the login redirect.',
           'closingIssuesReferences' => [{ 'number' => 3, 'url' => ISSUE, 'id' => 'I_1' }] }.freeze

  def plan(pull = PULL, **) = Shaka::Finish.new(pull, **).plan

  def test_a_default_finish_writes_the_description_and_checkpoint_without_local_validation_or_review
    result = plan

    assert_equal %w[recover_task description checkpoint hand_back], result.fetch('steps')
    assert_equal %w[local_validation review screenshots], result.fetch('skipped').keys
    assert_equal 'never', result.fetch('merge')
    assert_equal [HEAD, 'main', BASE, false], result.values_at('head', 'base', 'base_head', 'draft')
    assert_equal [{ 'number' => 3, 'url' => ISSUE }], result.fetch('linked_issues')
    assert_includes result.fetch('unavailable'), 'original request'
  end

  def test_with_review_adds_review_before_the_description
    result = plan(review: true)

    assert_equal %w[recover_task review description checkpoint hand_back], result.fetch('steps')
    refute result.fetch('skipped').key?('review')
  end

  def test_with_screenshots_adds_ui_evidence_before_the_description
    result = plan(screenshots: true)

    assert_equal %w[recover_task screenshots description checkpoint hand_back], result.fetch('steps')
    assert_equal %w[local_validation review], result.fetch('skipped').keys
    assert_equal %w[recover_task review screenshots description checkpoint hand_back],
                 plan(review: true, screenshots: true).fetch('steps')
  end

  def test_fixes_go_on_top_of_the_branch_of_a_same_repository_pr
    fixes = plan.fetch('fixes')

    assert_equal({ 'push' => true, 'repository' => 'acme/app', 'branch' => 'pi/fix-login',
                   'clone_url' => 'https://github.com/acme/app.git', 'rewrite' => false }, fixes)
  end

  def test_fixes_go_to_the_fork_branch_when_its_author_allows_maintainer_edits
    pull = PULL.merge('isCrossRepository' => true, 'maintainerCanModify' => true,
                      'headRepositoryOwner' => { 'login' => 'teammate' })

    fixes = plan(pull).fetch('fixes')

    assert_equal ['teammate/app', 'pi/fix-login', false], fixes.values_at('repository', 'branch', 'rewrite')
  end

  def test_a_fork_without_maintainer_edits_gets_fixes_reported_instead_of_pushed
    pull = PULL.merge('isCrossRepository' => true, 'maintainerCanModify' => false)

    fixes = plan(pull).fetch('fixes')

    refute fixes.fetch('push')
    assert_includes fixes.fetch('reason'), 'Report each fix'
    refute fixes.key?('branch')
  end

  def test_a_branch_name_with_shell_characters_gets_fixes_reported
    ['x$(touch pwned)', '-upload-pack=evil', 'a..b', "a\nb"].each do |name|
      fixes = plan(PULL.merge('headRefName' => name)).fetch('fixes')

      refute fixes.fetch('push'), name
      refute_includes fixes.to_json, name
    end
  end

  def test_a_deleted_head_repository_gets_fixes_reported
    refute plan(PULL.merge('headRepository' => nil)).dig('fixes', 'push')
  end

  def test_the_label_requests_a_finish_but_is_not_required
    labelled = PULL.merge('labels' => [{ 'name' => 'ready-for-shaka' }])

    assert plan(labelled).fetch('requested_by_label')
    refute plan.fetch('requested_by_label')
    assert_equal plan.fetch('steps'), plan(labelled).fetch('steps')
  end

  def test_refuses_a_closed_or_merged_pr
    %w[CLOSED MERGED].each do |state|
      error = assert_raises(Shaka::Error) { plan(PULL.merge('state' => state)) }

      assert_includes error.message, 'needs an open PR'
    end
  end

  def test_refuses_a_pr_a_shaka_task_owns
    body = "Author text\n<!-- shaka:begin -->\n<details>\n<summary>WIP Details</summary>\n\n" \
           "| Field | Value |\n| --- | --- |\n\n</details>\n<!-- shaka:end -->"

    error = assert_raises(Shaka::Error) { plan(PULL.merge('body' => body)) }

    assert_includes error.message, 'take it over'
  end

  # A blocked checkpoint makes the PR a draft, so the finish's own rereads must still return its head.
  def test_a_reread_during_publication_reports_a_draft_instead_of_refusing_it
    result = plan(PULL.merge('isDraft' => true), reread: true)

    assert_equal [HEAD, true], result.values_at('head', 'draft')
  end

  # A body marker could be pasted by the author, so even a draft under Shaka's warning waits for a person.
  def test_refuses_every_draft
    ['', "<!-- shaka:merge-warning:begin -->\n> **Do not merge yet**"].each do |body|
      error = assert_raises(Shaka::Error) { plan(PULL.merge('isDraft' => true, 'body' => body)) }

      assert_includes error.message, 'mark it ready first'
    end
  end

  def test_an_earlier_finish_region_without_wip_details_can_be_finished_again
    body = "Author text\r\n<!-- shaka:begin -->\r\n<!-- shaka:verification-line -->\r\nLine\r\n<!-- shaka:end -->"

    assert_equal HEAD, plan(PULL.merge('body' => body)).fetch('head')
  end

  # Publication would replace the author's text between quoted markers.
  def test_refuses_markers_around_text_shaka_did_not_write
    body = "```\n<!-- shaka:begin -->\nexample\n<!-- shaka:end -->\n```"

    error = assert_raises(Shaka::Error) { plan(PULL.merge('body' => body)) }

    assert_includes error.message, 'remove them first'
  end
end
