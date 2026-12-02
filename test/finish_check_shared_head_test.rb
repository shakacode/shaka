# frozen_string_literal: true

require_relative 'finish_check_fixture'

# GitHub keeps one status per commit, so every open PR on that commit decides it, whichever PR's run writes last.
class FinishCheckSharedHeadTest < Minitest::Test
  include FinishCheckFixture

  def setup
    @shared = [entry(7), entry(8), entry(9, state: 'closed')]
    @skipped = client(8, body: 'Shaka: skip — sneak it in')
    @unfinished = client(7, body: '')
    @finished = client(7, comments: [checkpoint])
  end

  def entry(number, state: 'open')
    { 'number' => number, 'state' => state, 'head' => { 'sha' => HEAD } }
  end

  def client(number, comments: [], **)
    FakeGitHub.new(pull: pull_data(**), comments:, number:, shared: @shared)
  end

  def run_from(github, others) = Shaka::FinishCheck.new(github, sibling: others.method(:fetch)).call(publish: true)

  def test_both_prs_runs_agree_that_an_unfinished_pr_holds_the_commit_at_failure
    from_skip = run_from(@skipped, { 7 => @unfinished })
    from_unfinished = run_from(@unfinished, { 8 => @skipped })

    assert_equal ['failure', 7], from_skip.values_at('state', 'shared_with')
    assert_match(/\APR #7: No checkpoint and no Shaka description/, from_skip['description'])
    assert_equal 'failure', from_unfinished['state']
    assert_nil from_unfinished['shared_with']
  end

  def test_the_commit_passes_when_every_open_pr_on_it_passes
    assert_equal 'success', run_from(@finished, { 8 => @skipped })['state']
    assert_equal 'success', run_from(@skipped, { 7 => @finished })['state']
  end

  def test_an_unfinished_fork_pr_on_the_same_commit_also_holds_it
    @shared << entry(10)
    fork = client(10, fork: true, body: '')

    assert_equal ['failure', 10], run_from(@finished, { 8 => @skipped, 10 => fork }).values_at('state', 'shared_with')
  end

  def test_a_closed_pr_writes_for_its_open_siblings_or_not_at_all
    closed = client(9, state: 'closed', body: '')
    result = run_from(closed, { 7 => @finished, 8 => @skipped })

    assert_equal ['success', 7], result.values_at('state', 'shared_with')
    @shared.replace([entry(9, state: 'closed')])
    alone = client(9, state: 'closed', body: '')
    assert_equal %w[no_open_pr], [run_from(alone, {})['basis']]
    assert_empty alone.statuses
  end
end
