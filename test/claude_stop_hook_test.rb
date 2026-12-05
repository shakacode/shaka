# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/hosts/claude_stop_hook'

# The Stop hook must remind an agent that owes PR work, and let every other turn end.
class ClaudeStopHookTest < Minitest::Test
  PUSHED = 'a' * 40
  BASE = 'b' * 40
  FETCHED = 'd' * 40
  URL = 'https://github.com/acme/widgets/pull/7'
  RUNTIME = ->(_cwd) { ['/repo', { 'PATH' => '/safe' }, 'git', 'gh'] }

  # Answers each command the hook runs by name; a nil answer is a failed command.
  class FakeRunner
    attr_reader :calls, :answers

    def initialize(answers)
      @answers = answers
      @calls = []
    end

    def call(_env, *command, chdir:)
      @calls << [command, chdir]
      @answers[name(command)]
    end

    private

    def name(command)
      return 'handoff' if command.include?(Shaka::ClaudeStopHook::HELPER)
      return command.take(3).join(' ') if command.first == 'gh'
      return "git #{command[3]}" unless command[3] == 'rev-parse'

      command[4] == '--verify' ? "git verify #{command[6]}" : 'git HEAD'
    end
  end

  def pull(state: 'OPEN', owner: 'acme', branch: 'task')
    JSON.generate('number' => 7, 'url' => URL, 'state' => state, 'headRefName' => branch,
                  'headRepository' => { 'name' => 'widgets' }, 'headRepositoryOwner' => { 'login' => owner })
  end

  def runner(owed: ['Publish the description for the current head.'], local: PUSHED, marker: PUSHED, pull: self.pull)
    default = { 'data' => { 'repository' => { 'defaultBranchRef' => { 'name' => 'main',
                                                                      'target' => { 'oid' => BASE } } } } }
    FakeRunner.new('git HEAD' => local, 'git symbolic-ref' => "refs/heads/task\n", 'git config' => marker,
                   'git remote' => "git@github.com:acme/widgets.git\n", "git verify #{BASE}^{commit}" => BASE,
                   'git verify refs/remotes/origin/main' => FETCHED, 'gh pr view' => pull,
                   'gh api graphql' => JSON.generate(default), 'handoff' => JSON.generate('owed' => owed))
  end

  def hook(runner) = Shaka::ClaudeStopHook.new(runner:, runtime: RUNTIME)

  def stop(runner, payload = { 'stop_hook_active' => false, 'cwd' => '/work' })
    hook(runner).call(JSON.generate(payload))
  end

  def handoff_command(fake) = fake.calls.find { |call, _| call.include?(Shaka::ClaudeStopHook::HELPER) }&.first

  # Break: ignoring handoff's owed list lets the agent end the turn with the description stale.
  def test_owed_work_blocks_the_turn_with_the_list
    status, message = stop(runner)
    assert_equal Shaka::ClaudeStopHook::BLOCK, status
    assert_includes message, URL
    assert_includes message, '- Publish the description for the current head.'
  end

  # Break: dropping --head or --ref makes handoff refuse or miss a teammate's push.
  def test_handoff_runs_for_the_pushed_head_against_the_default_branch_commit
    fake = runner
    stop(fake)
    assert_equal(['handoff', 'acme/widgets', '7', '--head', PUSHED, '--root', '/repo', '--ref', BASE],
                 handoff_command(fake).drop_while { it != 'handoff' })
    assert(fake.calls.all? { |_, chdir| chdir == '/repo' })
  end

  # Break: a live default-branch commit this checkout never fetched makes handoff fail, silently allowing the stop.
  def test_an_unfetched_default_commit_falls_back_to_the_fetched_default_branch
    fake = runner
    fake.answers.delete("git verify #{BASE}^{commit}")
    assert_equal Shaka::ClaudeStopHook::BLOCK, stop(fake).first
    assert_equal FETCHED, handoff_command(fake).last
  end

  # Break: trusting GH_REPO or gh's default repository can remind the agent about another repository's PR.
  def test_only_an_open_pull_from_origins_own_branch_counts
    fake = runner
    stop(fake)
    view = fake.calls.find { |call, _| call.take(3) == %w[gh pr view] }.first
    assert_equal %w[task --repo acme/widgets], view[3, 3]
    [pull(owner: 'someone-else'), pull(branch: 'other'), pull(state: 'MERGED'), nil].each do |answer|
      assert_equal [0, nil], stop(runner(pull: answer)), answer.inspect
    end
  end

  # Break: --short spells a branch shadowed by a same-named tag as heads/task, so its marker is never found.
  def test_the_marker_is_read_for_the_full_branch_name
    fake = runner
    stop(fake)
    config = fake.calls.find { |call, _| call[3] == 'config' }.first
    assert_equal 'branch.task.shakaAcceptedHead', config.last
  end

  def test_nothing_owed_lets_the_turn_end
    assert_equal [0, nil], stop(runner(owed: []))
  end

  # Break: without the once-per-turn rule an item the agent cannot settle traps it until the host's cap.
  def test_a_turn_already_continued_by_a_stop_hook_ends_without_any_lookup
    fake = runner
    assert_equal [0, nil], stop(fake, 'stop_hook_active' => true, 'cwd' => '/work')
    assert_empty fake.calls
  end

  # Break: a lookup on every branch would spend GitHub calls in every Claude Code session.
  def test_a_branch_shaka_never_pushed_makes_no_github_call
    fake = runner(marker: nil)
    assert_equal [0, nil], stop(fake)
    assert(fake.calls.none? { |command, _| command.first == 'gh' })
  end

  # Break: a failed lookup counted as nothing owed lets the unpushed check alone block while GitHub is down.
  def test_failed_lookups_fail_open_even_with_unpushed_commits
    ['handoff', 'gh api graphql', 'git remote'].each do |failing|
      fake = runner(local: 'c' * 40)
      fake.answers.delete(failing)
      assert_equal [0, nil], stop(fake), failing
    end
  end

  # Break: unpushed commits leave the PR description describing an older head.
  def test_unpushed_local_commits_are_owed
    status, message = stop(runner(owed: [], local: 'c' * 40))
    assert_equal Shaka::ClaudeStopHook::BLOCK, status
    assert_includes message, 'Local commit ccccccc is not the head this checkout pushed'
  end

  # Break: reading command output in a US-ASCII locale makes strip raise on handoff's UTF-8 status line.
  def test_the_runner_reads_command_output_as_utf8
    external = Encoding.default_external
    Encoding.default_external = Encoding::US_ASCII
    output = Shaka::ClaudeStopHookProcess::RUNNER.call({}, RbConfig.ruby, '-e', 'print "PR · open"', chdir: Dir.pwd)
    assert_equal 'PR · open', output.strip
  ensure
    Encoding.default_external = external
  end

  def test_unreadable_input_lets_the_turn_end
    assert_equal [0, nil], hook(runner).call('{')
    assert_equal [0, nil], hook(runner).call('[]')
  end
end

# The hook runs at every turn end, often in a checkout under review, so it must not run that checkout's tools.
class ClaudeStopHookPathTest < Minitest::Test
  # Break: running git from the inherited PATH executes a git committed in the checkout at every turn end.
  def test_the_subcommand_never_runs_a_git_committed_in_the_checkout
    Dir.mktmpdir do |dir|
      system('git', 'init', '-q', dir, exception: true)
      sentinel = File.join(dir, 'ran')
      bin = planted_git(dir, sentinel)
      status = helper_stop(dir, 'PATH' => [bin, ENV.fetch('PATH')].join(File::PATH_SEPARATOR))
      assert_equal 0, status.exitstatus
      refute_path_exists sentinel
    end
  end

  private

  def planted_git(dir, sentinel)
    bin = File.join(dir, 'bin')
    FileUtils.mkdir_p(bin)
    File.write(File.join(bin, 'git'), "#!/bin/sh\ntouch '#{sentinel}'\nexit 1\n")
    File.chmod(0o755, File.join(bin, 'git'))
    bin
  end

  # The subcommand reads stdin and writes any reminder to stderr, which Claude Code returns to the agent.
  def helper_stop(dir, env)
    payload = JSON.generate('stop_hook_active' => false, 'cwd' => dir)
    helper = File.expand_path('../skills/shaka/scripts/shaka.rb', __dir__)
    Open3.capture3(env, RbConfig.ruby, helper, 'claude-stop-hook', stdin_data: payload).last
  end
end
