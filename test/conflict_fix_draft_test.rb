# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'branch_head_fixture'

# PR #1528: a validated conflict fix stayed local while its reviews ran, so GitHub kept showing the old conflict.
# The fix may reach the draft first; these tests cover the push and the merge gates that still wait for review.
class ConflictFixDraftPushTest < Minitest::Test
  include BranchHeadFixture

  def test_a_rebased_conflict_fix_reaches_the_same_branch_and_clears_the_conflict
    conflicted = push_conflicted_branch
    assert conflicts?(conflicted)

    fixed = resolve_by_rebase
    result = branch_head.push(rewrite: true)

    assert_equal [true, fixed, fixed], result.values_at('pushed', 'pushed_head', 'live')
    assert_equal [BRANCH, 'main'], remote_branches
    refute conflicts?(fixed)
  end

  private

  def push_conflicted_branch
    write_and_commit('task')
    branch_head.push
    published = git(@task, 'rev-parse', 'HEAD').strip
    git(@task, 'switch', '--quiet', 'main')
    write_and_commit('main')
    git(@task, 'push', '--quiet', 'origin', 'main')
    git(@task, 'switch', '--quiet', BRANCH)
    published
  end

  def resolve_by_rebase
    git(@task, 'rebase', '--quiet', '-X', 'theirs', 'main')
    git(@task, 'rev-parse', 'HEAD').strip
  end

  def write_and_commit(text)
    File.write(File.join(@task, 'shared.txt'), "#{text}\n")
    git(@task, 'add', 'shared.txt')
    commit(@task, text)
  end

  def remote_branches
    git(@origin, 'for-each-ref', '--format=%(refname:short)', 'refs/heads').lines(chomp: true).sort.reverse
  end

  # The origin holds both commits, so this is the merge GitHub would try.
  def conflicts?(head)
    _output, status = Open3.capture2e('git', '-C', @origin, 'merge-tree', '--write-tree', 'main', head)
    !status.success?
  end
end
