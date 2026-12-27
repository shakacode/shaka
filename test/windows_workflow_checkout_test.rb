# frozen_string_literal: true

require_relative 'test_helper'
require 'yaml'
require_relative '../.github/windows/session'

# The Windows check fetches its own checkout, so these tests run that step against a local repository.
class WindowsWorkflowCheckoutTest < Minitest::Test
  IDENTITY = %w[-c user.name=Test -c user.email=test@example.com].freeze

  def setup
    workflow = YAML.load_file(File.expand_path('../.github/workflows/windows.yml', __dir__))
    @script = workflow.dig('jobs', 'exercise', 'steps').find { |step| step['id'] == 'checkout' }.fetch('run')
    @directory = Dir.mktmpdir('windows-checkout')
    @work = File.join(@directory, 'work').tap { |path| FileUtils.mkdir_p(path) }
  end

  def teardown = FileUtils.remove_entry(@directory)

  # The detector compares with the base branch, so a checkout without history would treat every change as code.
  def test_checks_out_the_tested_commit_with_every_branch
    main, merge = commit_main_and_a_pull_request
    output, status = run_checkout(merge)

    assert_predicate status, :success?, output
    assert_equal merge, output.lines.last.strip
    assert_equal main, git(@work, 'merge-base', 'origin/main', 'HEAD')
  end

  def test_fails_after_three_tries_when_the_repository_cannot_be_read
    output, status = run_checkout('a' * 40)

    refute_predicate status, :success?
    assert_equal 2, output.lines.grep(/\Awaited/).size
  end

  def test_a_try_that_fails_is_followed_by_one_that_works
    merge = commit_main_and_a_pull_request.last
    server = File.join(@directory, 'server')
    File.rename(server, "#{server}-down")
    output, status = run_checkout(merge, on_wait: "mv '#{server}-down' '#{server}'")

    assert_predicate status, :success?, output
    assert_equal [1, merge], [output.lines.grep(/\Awaited/).size, output.lines.last.strip]
  end

  private

  def git(directory, *)
    output, status = Open3.capture2e('git', '-C', directory, *)
    assert_predicate status, :success?, output
    output.strip
  end

  # Like GitHub, leaves the pull request merge commit on no branch.
  def commit_main_and_a_pull_request
    origin = File.join(@directory, 'server/owner/repo').tap { |path| FileUtils.mkdir_p(path) }
    git(origin, 'init', '-q', '-b', 'main')
    git(origin, 'config', 'uploadpack.allowAnySHA1InWant', 'true')
    commits = [commit(origin), git(origin, 'checkout', '-q', '--detach').then { commit(origin) }]
    git(origin, 'checkout', '-q', 'main')
    commits
  end

  def commit(directory)
    git(directory, *IDENTITY, 'commit', '-q', '--allow-empty', '-m', 'Change')
    git(directory, 'rev-parse', 'HEAD')
  end

  # Replaces `sleep`, so the test does not wait between tries.
  def run_checkout(sha, on_wait: ':')
    env = { 'GITHUB_SERVER_URL' => File.join(@directory, 'server'), 'GITHUB_REPOSITORY' => 'owner/repo',
            'GITHUB_SHA' => sha }
    Open3.capture2e(env, bash, '--noprofile', '--norc', '-eo', 'pipefail', '-c',
                    "sleep() { echo \"waited $1\"; #{on_wait}; }\n#{@script}", chdir: @work)
  end

  # On Windows a bare `bash` can start the WSL launcher.
  def bash
    found = WindowsSession.new(@directory).git_bash_candidates.find { |path| File.file?(path) } if WINDOWS
    found || 'bash'
  end
end
