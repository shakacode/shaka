# frozen_string_literal: true

require_relative 'test_helper'
require 'yaml'

# The test shards fetch their own checkout with a time limit, so these tests run that step against a local repository.
class ValidateWorkflowCheckoutTest < Minitest::Test
  IDENTITY = %w[-c user.name=Test -c user.email=test@example.com].freeze
  # Stands in for GNU timeout: ends the first $SLOW tries the way a real time limit does.
  STUBS = <<~SH
    tries=0
    timeout() { echo "limit $1"; shift; tries=$((tries + 1)); [ "$tries" -gt "$SLOW" ] || return 124; "$@"; }
    sleep() { :; }
  SH

  def setup
    skip 'The shards run on Linux' if Gem.win_platform?

    workflow = YAML.load_file(File.expand_path('../.github/workflows/validate.yml', __dir__))
    @script = workflow.dig('jobs', 'test', 'steps').find { |step| step['id'] == 'checkout' }.fetch('run')
    @directory = Dir.mktmpdir('validate-checkout')
    @work = File.join(@directory, 'work').tap { |path| FileUtils.mkdir_p(path) }
  end

  def teardown = @directory && FileUtils.remove_entry(@directory)

  # The detector compares with the base branch. actions/checkout with full history brings the tags too.
  def test_checks_out_the_tested_commit_with_every_branch_and_tag
    main, merge = commit_main_and_a_pull_request
    output, status = run_checkout(merge)

    assert_predicate status, :success?, output
    assert_equal ['limit 15', merge], output.lines(chomp: true)
    assert_equal main, git(@work, 'merge-base', 'origin/main', 'HEAD')
    assert_equal 'v1.0.0', git(@work, 'tag')
  end

  def test_a_fetch_over_its_limit_is_replaced_by_a_new_one
    merge = commit_main_and_a_pull_request.last
    output, status = run_checkout(merge, slow: 2)

    assert_predicate status, :success?, output
    assert_equal ['limit 15', 'limit 30', 'limit 600', merge], output.lines(chomp: true)
  end

  def test_fails_after_three_tries
    output, status = run_checkout(commit_main_and_a_pull_request.last, slow: 3)

    refute_predicate status, :success?
    assert_equal 3, output.lines.grep(/\Alimit/).size
  end

  private

  def git(directory, *)
    output, status = Open3.capture2e('git', '-C', directory, *)
    raise output unless status.success?

    output.strip
  end

  # Like GitHub, leaves the pull request merge commit on no branch.
  def commit_main_and_a_pull_request
    origin = File.join(@directory, 'server/owner/repo').tap { |path| FileUtils.mkdir_p(path) }
    git(origin, 'init', '-q', '-b', 'main')
    git(origin, 'config', 'uploadpack.allowAnySHA1InWant', 'true')
    main = commit(origin)
    git(origin, 'tag', '--no-sign', 'v1.0.0')
    git(origin, 'checkout', '-q', '--detach')
    merge = commit(origin)
    git(origin, 'checkout', '-q', 'main')
    [main, merge]
  end

  def commit(directory)
    git(directory, *IDENTITY, '-c', 'commit.gpgSign=false', 'commit', '-q', '--allow-empty', '-m', 'Change')
    git(directory, 'rev-parse', 'HEAD')
  end

  def run_checkout(sha, slow: 0)
    env = { 'GITHUB_SERVER_URL' => File.join(@directory, 'server'), 'GITHUB_REPOSITORY' => 'owner/repo',
            'GITHUB_SHA' => sha, 'SLOW' => slow.to_s }
    Open3.capture2e(env, 'bash', '--noprofile', '--norc', '-eo', 'pipefail', '-c', "#{STUBS}#{@script}", chdir: @work)
  end
end
