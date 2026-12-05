# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/hosts/claude_stop_hook'

# The Stop hook must remind an agent that owes PR work, and let every other turn end.
class ClaudeStopHookTest < Minitest::Test
  PUSHED = 'a' * 40
  BASE = 'b' * 40
  URL = 'https://github.com/acme/widgets/pull/7'

  # Answers each command the hook runs by name; a nil answer is a failed command.
  class FakeRunner
    attr_reader :calls, :answers

    def initialize(answers)
      @answers = answers
      @calls = []
    end

    def call(*command, chdir:)
      @calls << [command, chdir]
      @answers[name(command)]
    end

    private

    def name(command)
      return 'handoff' if command.include?(Shaka::ClaudeStopHook::HELPER)
      return command.take(3).join(' ') if command.first == 'gh'

      command[3] == 'rev-parse' ? "git #{command[4]}" : "git #{command[3]}"
    end
  end

  def runner(owed: ['Publish the description for the current head.'], state: 'OPEN', local: PUSHED, marker: PUSHED)
    FakeRunner.new('git --show-toplevel' => "/repo\n", 'git HEAD' => local, 'git symbolic-ref' => "task\n",
                   'git config' => marker, 'gh pr view' => JSON.generate('url' => URL, 'state' => state),
                   'gh api graphql' => BASE, 'handoff' => JSON.generate('owed' => owed))
  end

  def hook(runner) = Shaka::ClaudeStopHook.new(runner:)

  def stop(runner, payload = { 'stop_hook_active' => false, 'cwd' => '/work' })
    hook(runner).call(JSON.generate(payload))
  end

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
    command, chdir = fake.calls.find { |call, _| call.include?(Shaka::ClaudeStopHook::HELPER) }
    assert_equal '/repo', chdir
    assert_equal(['handoff', 'acme/widgets', '7', '--head', PUSHED, '--root', '/repo', '--ref', BASE],
                 command.drop_while { it != 'handoff' })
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

  def test_a_closed_or_missing_pull_request_lets_the_turn_end
    assert_equal [0, nil], stop(runner(state: 'MERGED'))
    fake = runner
    fake.answers.delete('gh pr view')
    assert_equal [0, nil], stop(fake)
  end

  # Break: treating a failed handoff or base lookup as owed work would trap sessions when GitHub is down.
  def test_failed_lookups_fail_open
    fake = runner
    fake.answers.delete('handoff')
    assert_equal [0, nil], stop(fake)
    fake = runner
    fake.answers['gh api graphql'] = 'not a sha'
    assert_equal [0, nil], stop(fake)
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
    output = Shaka::ClaudeStopHook::Runner.call(RbConfig.ruby, '-e', 'print "PR · open"', chdir: Dir.pwd)
    assert_equal 'PR · open', output.strip
  ensure
    Encoding.default_external = external
  end

  def test_unreadable_input_lets_the_turn_end
    assert_equal [0, nil], hook(runner).call('{')
    assert_equal [0, nil], hook(runner).call('[]')
  end

  # The subcommand reads stdin and writes the reminder to stderr, which Claude Code returns to the agent.
  def test_the_helper_subcommand_allows_a_checkout_without_a_shaka_branch
    Dir.mktmpdir do |dir|
      system('git', 'init', '-q', dir, exception: true)
      payload = JSON.generate('stop_hook_active' => false, 'cwd' => dir)
      helper = File.expand_path('../skills/shaka/scripts/shaka.rb', __dir__)
      _output, error, status = Open3.capture3(RbConfig.ruby, helper, 'claude-stop-hook', stdin_data: payload)
      assert_equal 0, status.exitstatus, error
    end
  end
end
