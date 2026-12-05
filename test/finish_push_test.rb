# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'branch_head_fixture'
require_relative 'finish_command_test'
require 'json'
require 'shaka/finish/command'

# `shaka finish --push` against real Git: a bare origin standing in for the PR's repository, the finish's clone
# on the PR branch, and a teammate who pushes to it. GitHub's answers come from a stub runner.
class FinishPushTest < Minitest::Test
  include BranchHeadFixture
  include FinishCommandCapture

  def setup
    super
    git(@task, 'switch', '--quiet', '-c', 'pi/fix-login')
    @head = push_branch('author work')
  end

  def test_pushes_one_ordinary_descendant_onto_the_prs_own_branch
    fix = fix_commit('Fix the redirect')

    result, status = finish_push

    assert_equal [0, true, fix], [status, result['pushed'], result['pushed_head']]
    assert_equal fix, remote_head
    assert_equal @head, git(@task, 'rev-parse', "#{fix}^").strip
    assert_equal({ 'push' => true, 'repository' => 'acme/app', 'branch' => 'pi/fix-login' }, result['fixes'])
  end

  def test_refuses_when_origin_names_another_repository
    fix_commit('Fix')

    assert_refused(names: Shaka::Finish.method(:names_repository?))
  end

  def test_refuses_a_fork_whatever_maintainers_may_edit
    fix_commit('Fix')

    assert_refused(pull: { 'isCrossRepository' => true, 'maintainerCanModify' => true })
  end

  def test_refuses_another_checked_out_branch
    git(@task, 'switch', '--quiet', '-c', 'shaka/other')
    fix_commit('Fix')

    assert_refused
  end

  def test_refuses_when_the_pr_moved_since_the_read
    fix_commit('Fix')

    assert_refused(pull: { 'headRefOid' => 'e' * 40 })
  end

  # GitHub can lag a push; the branch on origin is what the lease protects.
  def test_refuses_a_teammate_push_github_has_not_reported_yet
    teammate_push_to('pi/fix-login', 'teammate')
    fix_commit('Fix')

    assert_refused(remote: false)
  end

  def test_never_rewrites_the_authors_commits
    git(@task, 'commit', '--quiet', '--amend', '--allow-empty', '-m', 'author work, reworded')

    assert_refused
  end

  def test_refuses_a_fix_that_changes_shaka_settings
    FileUtils.mkdir_p(File.join(@task, '.agents/shaka'))
    File.write(File.join(@task, '.agents/shaka/config.yml'), "version: 1\n")
    git(@task, 'add', '.agents')
    fix_commit('Change settings')

    assert_refused
  end

  def test_refuses_without_a_fix_commit
    assert_refused
  end

  private

  def finish_push(pull: {}, names: ->(url, repository) { url == @origin && repository == 'acme/app' })
    output, status = capture do
      Shaka::Finish::Command.run(['acme/app', '7', '--push', @head, '--root', @task], runner: runner(pull), names:)
    end
    [output.empty? ? {} : JSON.parse(output), status]
  end

  def assert_refused(remote: true, **)
    result, status = finish_push(**)

    refute_equal 0, status
    refute result['pushed']
    assert_equal @head, remote_head if remote
  end

  def runner(overrides) = finish_runner(FinishTest::PULL.merge('headRefOid' => @head).merge(overrides))

  def push_branch(message)
    commit(@task, message)
    git(@task, 'push', '--quiet', 'origin', 'HEAD:refs/heads/pi/fix-login')
    git(@task, 'rev-parse', 'HEAD').strip
  end

  def fix_commit(message)
    commit(@task, message)
    git(@task, 'rev-parse', 'HEAD').strip
  end

  def teammate_push_to(branch, message)
    git(@dir, 'clone', '--quiet', '--branch', branch, @origin, @teammate)
    commit(@teammate, message)
    git(@teammate, 'push', '--quiet', 'origin', branch)
  end

  def remote_head = git(@task, 'ls-remote', @origin, 'refs/heads/pi/fix-login').split("\t").first
end
