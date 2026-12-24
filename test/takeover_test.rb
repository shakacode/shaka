# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'branch_head_fixture'
require 'shaka/evidence/base_freshness'
require 'shaka/help'

# The checkout references/takeover.md gives for a fork PR: origin fetches from the base repository and pushes to
# the fork, so base comparisons never read the contributor's main.
class TakeoverForkCheckoutTest < Minitest::Test
  include BranchHeadFixture

  def setup
    super
    commit(@task, 'contribution')
    @fork = bare_copy('fork.git')
    git(@task, 'push', '--quiet', @fork, BRANCH)
    advance_base
    git(@task, 'remote', 'set-url', '--push', 'origin', @fork)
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

  def advance_base
    git(@task, 'switch', '--quiet', 'main')
    commit(@task, 'newer base')
    git(@task, 'push', '--quiet', 'origin', 'main')
    git(@task, 'switch', '--quiet', BRANCH)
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
