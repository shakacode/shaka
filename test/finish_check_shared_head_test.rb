# frozen_string_literal: true

require_relative 'finish_check_fixture'

# A status belongs to a commit, so a second open PR on the same commit must not lend it a success.
class FinishCheckSharedHeadTest < Minitest::Test
  include FinishCheckFixture

  def setup
    shared = [7, 8].map { |number| { 'number' => number, 'state' => 'open', 'head' => { 'sha' => HEAD } } } +
             [{ 'number' => 9, 'state' => 'closed', 'head' => { 'sha' => HEAD } }]
    @skipped = FakeGitHub.new(pull: pull_data(body: 'Shaka: skip — sneak it in'), comments: [], number: 8, shared:)
    @unfinished = FakeGitHub.new(pull: pull_data(body: ''), comments: [], shared:)
    @finished = FakeGitHub.new(pull: pull_data, comments: [checkpoint], shared:)
  end

  def test_a_skip_line_on_another_pr_cannot_pass_an_unfinished_pr_on_the_same_commit
    result = Shaka::FinishCheck.new(@skipped, sibling: { 7 => @unfinished }.method(:fetch)).call

    assert_equal ['failure', 7], result.values_at('state', 'shared_with')
    assert_match(/\APR #7: No checkpoint and no Shaka description/, result['description'])
  end

  def test_the_commit_passes_when_every_open_pr_on_it_passes
    result = Shaka::FinishCheck.new(@finished, sibling: { 8 => @skipped }.method(:fetch)).call

    assert_equal 'success', result['state']
  end
end
