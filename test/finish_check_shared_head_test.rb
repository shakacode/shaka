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

  def test_a_fork_pr_on_a_teammates_commit_shares_its_result_instead_of_holding_it
    @shared << entry(10)
    fork = client(10, fork: true, body: '')
    others = { 7 => @finished, 8 => @skipped, 10 => fork }

    assert_equal 'success', run_from(@finished, others)['state']
    assert_equal ['success', 7], run_from(fork, others).values_at('state', 'shared_with')
  end

  def test_fork_prs_alone_on_a_commit_all_decide_it
    @shared.replace([entry(10), entry(11)])
    finished_fork = FakeGitHub.new(pull: pull_data(fork: true), comments: [checkpoint(author: 'maintainer')],
                                   number: 10, shared: @shared)
    unfinished_fork = FakeGitHub.new(pull: pull_data(fork: true, body: ''), comments: [], number: 11, shared: @shared)

    assert_equal ['failure', 11], run_from(finished_fork, { 11 => unfinished_fork }).values_at('state', 'shared_with')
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
