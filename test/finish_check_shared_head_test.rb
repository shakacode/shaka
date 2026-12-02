# frozen_string_literal: true

require_relative 'finish_check_fixture'

# A status belongs to a commit, so a second open PR on the same commit must not lend it a success.
class FinishCheckSharedHeadTest < Minitest::Test
  include FinishCheckFixture

  def setup
    shared = [entry(7), entry(8), entry(9, state: 'closed'), entry(10, repo: 'stranger/repo')]
    @skipped = FakeGitHub.new(pull: pull_data(body: 'Shaka: skip — sneak it in'), comments: [], number: 8, shared:)
    @unfinished = FakeGitHub.new(pull: pull_data(body: ''), comments: [], shared:)
    @finished = FakeGitHub.new(pull: pull_data, comments: [checkpoint], shared:)
  end

  def entry(number, state: 'open', repo: 'owner/repo')
    { 'number' => number, 'state' => state, 'head' => { 'sha' => HEAD, 'repo' => { 'full_name' => repo } } }
  end

  # The sibling table has no fork PR #10, so consulting it would raise.
  def test_same_repository_prs_that_pass_keep_success_and_fork_prs_are_not_consulted
    result = Shaka::FinishCheck.new(@finished, sibling: { 8 => @skipped }.method(:fetch)).call

    assert_equal 'success', result['state']
  end

  def test_a_skip_line_on_another_pr_cannot_pass_an_unfinished_pr_on_the_same_commit
    result = Shaka::FinishCheck.new(@skipped, sibling: { 7 => @unfinished }.method(:fetch)).call

    assert_equal ['failure', 7], result.values_at('state', 'shared_with')
    assert_match(/\APR #7: No checkpoint and no Shaka description/, result['description'])
  end
end
