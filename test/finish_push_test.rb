# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'branch_head_fixture'
require_relative 'finish_command_test'
require 'json'
require 'shaka/finish/command'

# Real Git for `shaka finish --push`: a bare origin standing in for the PR's repository, the finish's clone on
# the PR branch, and a teammate who pushes to it. GitHub's answers come from a stub runner.
module FinishPushFixture
  include BranchHeadFixture
  include FinishCommandCapture

  def setup
    super
    git(@task, 'switch', '--quiet', '-c', 'pi/fix-login')
    @head = push_branch('author work')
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
    git(@teammate, 'rev-parse', 'HEAD').strip
  end

  def remote_head = git(@task, 'ls-remote', @origin, 'refs/heads/pi/fix-login').split("\t").first
end

# Where `shaka finish --push` sends fix commits, and every case where it refuses.
class FinishPushTest < Minitest::Test
  include FinishPushFixture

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
    theirs = teammate_push_to('pi/fix-login', 'teammate')
    fix_commit('Fix')

    assert_refused(remote: false)
    assert_equal theirs, remote_head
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

  # The author may mark the PR a draft while the fix is prepared; a finish adds nothing to a draft.
  def test_refuses_a_draft
    fix_commit('Fix')

    assert_refused(pull: { 'isDraft' => true })
  end

  def test_refuses_without_a_fix_commit
    assert_refused
  end
end

# A branch that moves during the push, or a push whose outcome is uncertain, never misreports the remote.
class FinishPushRecoveryTest < Minitest::Test
  include FinishPushFixture

  # The settings guard inspected one commit; a branch that moves after it pushes nothing.
  def test_pushes_only_the_tip_the_settings_guard_inspected
    fix_commit('Fix')

    after_guard(-> { fix_commit('Added after the check') }) { assert_refused }
  end

  # Another process in this checkout pushes and accepts a later commit mid-push; the lease stays on the plan head.
  def test_pushes_only_on_the_plan_head
    middle = fix_commit('Middle')
    fix_commit('Fix')
    advance = lambda do
      git(@task, 'push', '--quiet', 'origin', "#{middle}:refs/heads/pi/fix-login")
      branch_head.accept(middle)
    end

    after_guard(advance) { assert_refused(remote: false) }
    assert_equal middle, remote_head
  end

  # A push whose acknowledgement is lost may still have landed; origin holding the fix pauses with its head.
  def test_a_push_that_errors_after_landing_pauses_with_its_head
    fix = fix_commit('Fix')
    lost_reply = lambda do |push, *arguments|
      push.call(*arguments)
      raise Shaka::Error, 'git push timed out, so it may have landed'
    end

    result, status = replacing_push(lost_reply) { finish_push }

    assert_equal [2, true, fix, 'unconfirmed'], [status, result['pushed'], result['pushed_head'], result['state']]
    assert_equal fix, remote_head
  end

  def test_a_push_that_errors_without_landing_is_refused
    fix_commit('Fix')

    replacing_push(->(*) { raise Shaka::Error, 'git push was refused' }) { assert_refused }
  end

  # A push that landed but could not be recorded keeps its pushed head and pauses instead of reading as unpushed.
  def test_a_landed_push_that_cannot_be_recorded_pauses_with_its_head
    branch_head.accept(@head)
    fix = fix_commit('Fix')
    accept = Shaka::BranchHead.instance_method(:accept)
    Shaka::BranchHead.define_method(:accept) { |*| raise Shaka::Error, 'config is locked' }

    result, status = finish_push

    assert_equal [2, true, 'unconfirmed', fix], [status, result['pushed'], result['state'], result['pushed_head']]
    assert_equal fix, remote_head
  ensure
    Shaka::BranchHead.define_method(:accept, accept)
  end

  private

  # Runs `after` once the settings guard passes, then restores the guard.
  def after_guard(after)
    guard = Shaka::Configuration::FeatureGuard.method(:check)
    Shaka::Configuration::FeatureGuard.define_singleton_method(:check) { |**options| guard.call(**options).tap { after.call } }
    yield
  ensure
    Shaka::Configuration::FeatureGuard.define_singleton_method(:check, guard)
  end

  # Replaces the Git push with `replacement`, which receives the real push first.
  def replacing_push(replacement)
    push = Shaka::BranchHead::Destination.instance_method(:push)
    Shaka::BranchHead::Destination.define_method(:push) { |*arguments| replacement.call(push.bind(self), *arguments) }
    yield
  ensure
    Shaka::BranchHead::Destination.define_method(:push, push)
  end
end
