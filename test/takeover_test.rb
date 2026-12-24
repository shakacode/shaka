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
  # Valid branch names a shell would run if they were pasted into a command.
  SHELL_NAMES = ['fix;touch${IFS}ran', '$(touch${IFS}ran)'].freeze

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

  def test_the_documented_checkout_passes_the_contributors_branch_name_as_data
    SHELL_NAMES.each do |head|
      check_out(head)

      assert_equal "refs/heads/#{head}", git(@task, 'symbolic-ref', 'HEAD').strip
      assert_equal @contribution, git(@task, 'rev-parse', 'HEAD').strip
      refute_path_exists File.join(@task, 'ran')
    end
  end

  def test_the_documented_checkout_stops_on_a_name_that_collides_with_the_base_branch
    %w[main main/fix].each do |head|
      _output, status = run_checkout(head)

      refute_predicate status, :success?, head
      assert_equal git(@origin, 'rev-parse', 'main'), git(@task, 'rev-parse', 'HEAD'), head
    end
  end

  def test_the_documented_checkout_marks_itself_for_the_stop_hook
    assert_equal 'true', git(@task, 'config', '--local', '--get', 'shaka.forkTakeover').strip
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

  def check_out(head)
    output, status = run_checkout(head)
    assert_predicate status, :success?, output
  end

  # Runs the commands from references/takeover.md in a new clone of the base repository.
  def run_checkout(head)
    @task = File.join(@dir, "takeover-#{head.hash}")
    git(@dir, 'clone', '--quiet', @origin, @task)
    script = CHECKOUT.sub('https://github.com/$HEAD_REPOSITORY.git', @fork).sub('pull/N/', 'pull/42/')
    Open3.capture2e({ 'HEAD_BRANCH' => head }, 'sh', '-c', script, chdir: @task)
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
