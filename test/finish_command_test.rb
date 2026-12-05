# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'fileutils'
require 'stringio'
require 'tmpdir'
require 'shaka/finish/command'
require_relative 'finish_test'

# Swaps PATH and captures the command's output for these tests.
module FinishCommandCapture
  private

  def with_path(path)
    original = ENV.fetch('PATH')
    ENV['PATH'] = path
    yield
  ensure
    ENV['PATH'] = original
  end

  def capture
    stdout = StringIO.new
    original = $stdout
    $stdout = stdout
    stderr = $stderr
    $stderr = StringIO.new
    status = yield
    [stdout.string, status]
  ensure
    $stdout = original
    $stderr = stderr
  end
end

# The finish command reads the live PR and its head's hosted checks through gh and prints the plan.
class FinishCommandTest < Minitest::Test
  include FinishCommandCapture

  STATUS = FinishTest::STATUS
  PULL = FinishTest::PULL
  HEAD = FinishTest::HEAD
  RUNS = { 'total_count' => 2, 'check_runs' => [
    { 'name' => 'validate', 'status' => 'completed', 'conclusion' => 'failure', 'head_sha' => HEAD,
      'details_url' => 'https://ci/1' },
    { 'name' => 'lint', 'status' => 'in_progress', 'conclusion' => nil, 'head_sha' => HEAD, 'details_url' => '' }
  ] }.freeze
  STATUSES = { 'sha' => HEAD, 'total_count' => 1,
               'statuses' => [{ 'context' => 'ci/legacy', 'state' => 'success', 'target_url' => '' }] }.freeze

  def test_a_gh_inside_the_checkout_never_runs
    skip 'The stand-in gh commands are POSIX shell scripts' if Gem.win_platform?
    Dir.mktmpdir do |directory|
      checkout, path = two_gh_commands(directory)

      output, status = with_path(path) { capture { Shaka::Finish::Command.run(['acme/app', '7', '--root', checkout]) } }

      assert_equal [0, HEAD], [status, JSON.parse(output).fetch('head')]
      refute_path_exists File.join(directory, 'candidate-ran')
    end
  end

  def test_hosted_checks_count_check_runs_and_commit_statuses_for_the_head
    output, status = capture { Shaka::Finish::Command.run(['https://github.com/acme/app/pull/7', '--review'], runner:) }

    checks = JSON.parse(output).fetch('hosted_checks')
    assert_equal 0, status
    assert_equal [HEAD, 3], checks.values_at('head', 'total')
    assert_equal [{ 'name' => 'lint', 'link' => '' }], checks.fetch('pending')
    assert_equal [['ci/legacy', 'pass', ''], ['lint', 'pending', ''], %w[validate fail https://ci/1]],
                 checks.fetch('states')
    assert_equal({ 'fail' => 1, 'pending' => 1, 'pass' => 1 }, checks.fetch('counts'))
    assert_equal [{ 'name' => 'validate', 'link' => 'https://ci/1' }], checks.fetch('failed')
  end

  # shaka/evidence passes only after a finish publishes, so it is neither a failure to fix nor a reread change.
  def test_hosted_checks_leave_out_the_shaka_evidence_status
    evidence = { 'context' => 'shaka/evidence', 'state' => 'failure', 'target_url' => 'https://run/1' }
    statuses = STATUSES.merge('total_count' => 2, 'statuses' => STATUSES['statuses'] + [evidence])
    output, = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: runner(statuses:)) }

    checks = JSON.parse(output).fetch('hosted_checks')
    assert_equal [3, { 'fail' => 1, 'pending' => 1, 'pass' => 1 }], checks.values_at('total', 'counts')
    assert_equal [{ 'name' => 'validate', 'link' => 'https://ci/1' }], checks.fetch('failed')
    refute(checks.fetch('states').any? { it.first == 'shaka/evidence' })
  end

  # `description` refuses a settings change, so a finish stops before an optional step publishes anything.
  def test_refuses_a_pr_that_changes_shaka_settings
    _output, status = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: runner('.agents/shaka/config.yml')) }

    assert_equal 1, status
  end

  # GH_HOST can point gh at an Enterprise host with the same owner, repository, and number.
  def test_refuses_a_pr_from_another_host
    enterprise = lambda do |_argv, stdin_data:|
      [JSON.generate(PULL.merge('url' => 'https://ghe.example/acme/app/pull/7')), stdin_data, STATUS.new(0)]
    end

    _output, status = capture { Shaka::Finish::Command.run(['acme/app', '7'], runner: enterprise) }

    assert_equal 1, status
  end

  def test_the_command_refuses_a_missing_pr_number
    _output, status = capture { Shaka::Finish::Command.run(['acme/app'], runner: ->(*) { flunk 'read GitHub' }) }

    assert_equal 1, status
  end

  private

  def runner(file = 'app.rb', statuses: STATUSES)
    lambda do |argv, stdin_data:|
      assert_kind_of String, stdin_data
      body = if argv[1] == 'pr' then PULL
             elsif argv[2].include?('/check-runs') then RUNS
             elsif argv[2].include?("/commits/#{HEAD}/status") then statuses
             elsif argv[2].include?('/pulls/7/files') then [{ 'filename' => file, 'status' => 'modified' }]
             else flunk("Unexpected command: #{argv.inspect}")
             end
      [JSON.generate(body), '', STATUS.new(0)]
    end
  end

  # A checkout whose bin/gh comes first on PATH and would leave a sentinel, then a trusted gh that answers.
  def two_gh_commands(directory)
    checkout = File.join(directory, 'checkout')
    trusted = File.join(directory, 'trusted')
    FileUtils.mkdir_p([File.join(checkout, 'bin'), trusted])
    system('git', 'init', '-q', checkout, exception: true)
    script(File.join(checkout, 'bin', 'gh'), "touch #{File.join(directory, 'candidate-ran')}\nexit 1")
    script(File.join(trusted, 'gh'), trusted_gh)
    [checkout, [File.join(checkout, 'bin'), trusted, ENV.fetch('PATH')].join(File::PATH_SEPARATOR)]
  end

  def trusted_gh
    <<~SH
      case "$1$2" in
        pr*) echo '#{JSON.generate(PULL)}' ;;
        *files*) echo '[{"filename":"app.rb","status":"modified"}]' ;;
        *check-runs*) echo '{"total_count":0,"check_runs":[]}' ;;
        *) echo '{"sha":"#{HEAD}","total_count":0,"statuses":[]}' ;;
      esac
    SH
  end

  def script(file, body)
    File.write(file, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, file)
  end
end
