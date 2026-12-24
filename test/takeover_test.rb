# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'branch_head_fixture'
require 'shaka/evidence/base_freshness'
require 'shaka/help'

# The checkout references/takeover.md gives for a fork PR: origin fetches from the base repository and pushes to
# the fork, so base comparisons never read the contributor's main.
class TakeoverForkCheckoutTest < Minitest::Test
  include BranchHeadFixture

  CHECKOUT = File.read(File.expand_path('../skills/shaka/references/takeover.md', __dir__), encoding: 'UTF-8')
                 .match(/^```bash\n(git remote set-url.*?)^```/m)[1]
  # Names that collide with the clone's own refs, and names a shell would run if they were pasted in.
  HEADS = %w[main main/fix origin/main refs/remotes/origin/main fix;touch${IFS}ran $(touch${IFS}ran)].freeze

  def setup
    super
    commit(@task, 'contribution')
    @contribution = git(@task, 'rev-parse', 'HEAD').strip
    git(@task, 'push', '--quiet', 'origin', "#{BRANCH}:refs/pull/42/head")
    @fork = bare_copy('fork.git')
    git(@task, 'push', '--quiet', @fork, BRANCH)
    advance_base
    check_out(BRANCH)
  end

  def test_the_documented_checkout_holds_the_pr_head_whatever_the_fork_calls_its_branch
    base = git(@origin, 'rev-parse', 'main').strip
    HEADS.each do |head|
      check_out(head)

      assert_equal "refs/heads/#{head}", git(@task, 'symbolic-ref', 'HEAD').strip
      assert_equal @contribution, git(@task, 'rev-parse', 'HEAD').strip, head
      # The last line, since Git first warns that a branch named like the base's ref is ambiguous.
      assert_equal base, git(@task, 'rev-parse', 'refs/remotes/origin/main').lines.last.strip, head
    end
  end

  def test_the_base_comparison_reads_the_base_repository
    assert_equal 1, Shaka::Evidence::BaseFreshness.check(root: @task, base: 'main').fetch('behind')
  end

  def test_a_contributor_push_after_acceptance_pauses_the_takeover
    accept(check.fetch('live'))
    contributor_push

    assert_equal 'moved', check['state']
    refute branch_head.push['pushed']
  end

  def test_a_fix_reaches_only_the_forks_branch
    accept(check.fetch('live'))
    commit(@task, 'maintainer fix')

    assert branch_head.push['pushed']
    assert_equal git(@task, 'rev-parse', 'HEAD'), git(@fork, 'rev-parse', BRANCH)
    assert_empty git(@origin, 'branch', '--list', BRANCH)
  end

  private

  # Runs the commands from references/takeover.md in a new clone of the base repository.
  def check_out(head)
    @task = File.join(@dir, "takeover-#{head.hash}")
    git(@dir, 'clone', '--quiet', @origin, @task)
    script = CHECKOUT.sub('https://github.com/$HEAD_REPOSITORY.git', @fork).sub('pull/N/', 'pull/42/')
    output, status = Open3.capture2e({ 'HEAD_BRANCH' => head }, 'sh', '-e', '-c', script, chdir: @task)
    assert_predicate status, :success?, output
    refute_path_exists File.join(@task, 'ran'), 'the shell ran part of the branch name'
  end

  def advance_base
    git(@task, 'switch', '--quiet', 'main')
    commit(@task, 'newer base')
    git(@task, 'push', '--quiet', 'origin', 'main')
  end

  def contributor_push
    git(@dir, 'clone', '--quiet', '--branch', BRANCH, @fork, @teammate)
    commit(@teammate, 'contributor')
    git(@teammate, 'push', '--quiet', 'origin', BRANCH)
  end
end

class TakeoverHelpTest < Minitest::Test
  PULL = 'https://github.com/OWNER/REPO/pull/123'

  def test_help_offers_review_only_polish_and_takeover_together
    topics = %w[reviews polish takeover].map { |id| Shaka::Help::Catalog.load.find(id) }

    assert_equal(["/shaka Review only: #{PULL}", "/shaka polish #{PULL}", "/shaka takeover #{PULL}"],
                 topics.map { |topic| topic.fetch('prompts').first })
    assert_equal ['review'], topics.map { |topic| topic.fetch('group') }.uniq
  end
end
