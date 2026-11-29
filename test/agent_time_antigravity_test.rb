# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'agent_time_fixture'
require 'shaka/publication/timings_details'

# Antigravity transcript turn boundaries, tool spans, and waiting time.
class AgentTimeAntigravityTurnsTest < Minitest::Test
  include AntigravityAgentTimeFixture

  def test_turns_split_model_tool_and_waiting_time
    entry = summarize(antigravity_records)

    # Turn 1: 10:00:00..10:10:00 (10m) minus 1m question = 9m active; 2m validation + 30s merged files; 6m 30s model.
    # Turn 2: background wake 11:00:00..11:01:00 (1m) with 10s files and 50s model; idle gap is not between_turns.
    assert_equal [600_000, 60_000, 440_000, 0],
                 entry.values_at('active_ms', 'waiting_ms', 'model_ms', 'between_turns_ms')
    assert_equal({ 'validation' => 120_000, 'files' => 40_000 }, entry['tools'])
  end

  def test_time_before_a_persons_next_message_counts_between_turns
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:01:00'),
               ag_user(2, '10:31:00'), ag_planner(3, '10:32:00')]

    assert_equal [120_000, 30 * 60_000], summarize(records).values_at('active_ms', 'between_turns_ms')
  end

  def test_a_non_explicit_user_wake_does_not_count_between_turns
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:01:00'),
               ag_user(2, '10:51:00', source: 'SYSTEM'), ag_planner(3, '10:52:00')]

    assert_equal [120_000, 0], summarize(records).values_at('active_ms', 'between_turns_ms')
  end

  def test_parallel_tools_of_different_categories_merge_against_model_time
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:00:00', ag_tool('ask_question'), ag_cmd('git status')),
               ag_generic(2, '10:04:00', '10:05:00'), ag_generic(3, '10:04:30', '10:04:50'),
               ag_planner(4, '10:10:00')]

    entry = summarize(records)

    assert_equal [540_000, 60_000, 540_000], entry.values_at('active_ms', 'waiting_ms', 'model_ms')
    assert_equal({ 'git_github' => 20_000 }, entry['tools'])
  end

  def test_generic_steps_without_completed_at_close_at_the_next_planner_step
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:00:00', ag_tool('read_file'), ag_tool('write_file')),
               ag_generic(2, '10:01:00'), ag_generic(3, '10:01:00'), ag_planner(4, '10:01:30')]

    entry = summarize(records)

    assert_equal [90_000, 60_000], entry.values_at('active_ms', 'model_ms')
    assert_equal({ 'files' => 30_000 }, entry['tools'])
  end

  def test_checkpoint_extends_active_turn_and_closes_open_generics
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:00:00', ag_cmd('bin/validate')),
               ag_generic(2, '10:01:00'), ag_checkpoint(3, '10:03:00'), ag_planner(4, '10:04:00'),
               ag_checkpoint(5, '10:50:00')]

    entry = summarize(records)

    assert_equal [240_000, 120_000], entry.values_at('active_ms', 'model_ms')
    assert_equal({ 'validation' => 120_000 }, entry['tools'])
  end

  def test_rewritten_step_index_keeps_its_place_and_last_version
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:00:00', ag_cmd('bin/validate')),
               ag_generic(2, '10:01:00'), ag_planner(3, '10:04:00'),
               ag_generic(2, '10:01:00', '10:03:00')]

    entry = summarize(records)

    assert_equal [240_000, 120_000], entry.values_at('active_ms', 'model_ms')
    assert_equal({ 'validation' => 120_000 }, entry['tools'])
  end

  def test_user_message_during_a_tool_joins_the_turn_without_overlap
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:00:00', ag_cmd('ls')),
               ag_generic(2, '10:00:00', '10:05:00'), ag_user(3, '10:02:00'), ag_planner(4, '10:06:00')]

    entry = summarize(records)

    assert_equal [360_000, 60_000, 0], entry.values_at('active_ms', 'model_ms', 'between_turns_ms')
    assert_equal({ 'shell' => 300_000 }, entry['tools'])
  end

  # A backgrounded run_command stays RUNNING without Completed At and later wakes via SYSTEM_MESSAGE.
  def test_background_command_counts_launch_window_not_background_wait
    running = ag_step(2, 'GENERIC', '10:00:10', 'status' => 'RUNNING', 'content' => "Created At: #{at('10:00:10')}\n")
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:00:00', ag_cmd('bin/validate')), running,
               ag_planner(3, '10:00:25'), ag_step(4, 'SYSTEM_MESSAGE', '10:05:00', 'source' => 'SYSTEM'),
               ag_planner(5, '10:05:00', ag_tool('read_file')), ag_generic(6, '10:05:05', '10:05:10'),
               ag_planner(7, '10:05:20')]

    entry = summarize(records)

    assert_equal [45_000, 25_000, 0], entry.values_at('active_ms', 'model_ms', 'between_turns_ms')
    assert_equal({ 'validation' => 15_000, 'files' => 5_000 }, entry['tools'])
  end
end

# Clipping at task start, open calls, malformed lines, tool categorization, and session carry.
class AgentTimeAntigravityEdgeTest < Minitest::Test
  include AntigravityAgentTimeFixture

  TOOL_CASES = {
    ['run_command', 'bin/validate'] => 'validation',
    ['run_command', 'git status'] => 'git_github',
    ['run_command', 'scripts/shaka review run --head x'] => 'review',
    ['run_command', 'scripts/shaka pr shakacode/shaka 1'] => 'helper',
    ['run_command', 'ls -la'] => 'shell',
    ['read_file', nil] => 'files', ['edit_file', nil] => 'files', ['write_file', nil] => 'files',
    ['grep_search', nil] => 'files', ['find_by_name', nil] => 'files', ['list_dir', nil] => 'files',
    ['ask_question', nil] => 'waiting',
    ['invoke_subagent', nil] => 'subagents', ['swarm', nil] => 'subagents', ['run_workflow', nil] => 'subagents',
    ['browser', nil] => 'browser_mcp', ['browser_subagent', nil] => 'browser_mcp',
    ['call_mcp_tool', nil] => 'browser_mcp', ['list_resources', nil] => 'browser_mcp',
    ['read_resource', nil] => 'browser_mcp', ['mcp_figma_get_design_context', nil] => 'browser_mcp',
    ['search_web', nil] => 'other_tools'
  }.freeze

  def test_antigravity_tool_names_map_to_expected_categories
    actual = TOOL_CASES.keys.to_h { |name, command| [[name, command], Shaka::ToolCategory.call(name, command)] }
    assert_equal TOOL_CASES, actual
  end

  def test_crossing_call_clips_to_task_start_and_earlier_finished_calls_are_omitted
    records = [ag_user(0, '09:50:00'), ag_planner(1, '09:51:00', ag_cmd('git status')),
               ag_generic(2, '09:52:00', '09:53:00'), ag_planner(3, '09:57:00', ag_cmd('bin/validate')),
               ag_generic(4, '09:58:00', '10:03:00'), ag_planner(5, '10:05:00')]

    entry = summarize(records, since: START)

    assert_equal [300_000, 120_000], entry.values_at('active_ms', 'model_ms')
    assert_equal({ 'validation' => 180_000 }, entry['tools'])
  end

  def test_unanswered_call_before_task_start_opens_no_turn
    records = [ag_user(0, '09:50:00'), ag_planner(1, '09:57:00', ag_cmd('bin/validate')),
               ag_generic(2, '09:58:00'), ag_user(3, '14:00:00'), ag_planner(4, '14:01:00')]

    entry = summarize(records, since: START)

    assert_equal 60_000, entry['active_ms']
    assert_empty entry['tools']
  end

  def test_running_call_beside_finished_sibling_counts_to_last_record
    records = [ag_user(0, '10:00:00'), ag_planner(1, '10:00:00', ag_cmd('bin/validate'), ag_tool('read_file')),
               ag_generic(2, '10:01:00'), ag_generic(3, '10:02:00', '10:04:00')]

    entry = summarize(records)

    assert_equal [240_000, 60_000], entry.values_at('active_ms', 'model_ms')
    assert_equal({ 'validation' => 180_000, 'files' => 120_000 }, entry['tools'])
  end

  def test_malformed_and_non_object_lines_are_skipped_without_failing
    bad_args = ag_step(3, 'PLANNER_RESPONSE', '10:02:00',
                       'tool_calls' => [{ 'name' => 'run_command', 'args' => 'not-a-hash' }])
    records = [ag_user(0, '10:00:00'), '{not json', '123',
               ag_planner(1, '10:00:00', ag_cmd('git status')), ag_generic(2, '10:01:00', '10:02:00'),
               bad_args, ag_generic(4, '10:02:10', '10:02:40'), ag_planner(5, '10:03:00')]

    entry = summarize_raw(records)

    assert_equal 180_000, entry['active_ms']
    assert_equal({ 'git_github' => 60_000, 'shell' => 30_000 }, entry['tools'])
  end

  def test_malformed_generic_in_a_batch_does_not_shift_later_tool_categories
    records = [ag_user(0, '10:00:00'),
               ag_planner(1, '10:00:00', ag_tool('ask_question'), ag_tool('read_file')),
               '{malformed generic step 2',
               ag_generic(3, '10:01:00', '10:02:00'),
               ag_planner(4, '10:03:00')]

    entry = summarize_raw(records)

    assert_equal [180_000, 0, 120_000], entry.values_at('active_ms', 'waiting_ms', 'model_ms')
    assert_equal({ 'files' => 60_000 }, entry['tools'])
  end

  def test_malformed_planner_tool_slot_preserves_later_slot_positions
    records = [ag_user(0, '10:00:00'),
               ag_planner(1, '10:00:00', nil, ag_tool('ask_question')),
               ag_generic(2, '10:01:00', '10:02:00'),
               ag_generic(3, '10:02:00', '10:04:00'),
               ag_planner(4, '10:05:00')]

    entry = summarize(records)

    assert_equal [180_000, 120_000, 180_000], entry.values_at('active_ms', 'waiting_ms', 'model_ms')
    assert_empty entry['tools']
  end
end

# Antigravity session discovery, mixed-host disambiguation, and privacy.
class AgentTimeAntigravitySessionTest < Minitest::Test
  include AntigravityAgentTimeFixture

  REDACTED = /SENSITIVE|#{Regexp.escape(CONVERSATION)}|brain|validate/

  def test_session_attaches_and_carries_antigravity_without_retaining_prose_or_ids
    Dir.mktmpdir do |home|
      sessions = attach_antigravity(home)
      assert_equal(%w[Codex Antigravity], sessions.map { |entry| entry['host'] })
      assert_equal(%w[Codex Antigravity], Shaka::AgentTime.read(body(sessions)).map { |entry| entry['host'] })
      refute_match(REDACTED, JSON.generate(sessions))
    end
  end

  def test_mixed_host_markers_omit_fresh_timing_and_preserve_carried_sessions
    Dir.mktmpdir do |home|
      write_transcript(home, claude_records)
      mixed = { 'CLAUDE_CODE_SESSION_ID' => SESSION, 'CLAUDE_CONFIG_DIR' => home }
      sessions = attach_antigravity(home, extra_env: mixed)

      assert_equal(['Codex'], sessions.map { |entry| entry['host'] })
    end
  end

  def test_empty_other_host_marker_leaves_antigravity_selected
    Dir.mktmpdir do |home|
      sessions = attach_antigravity(home, extra_env: { 'CLAUDE_CODE_SESSION_ID' => '' })
      assert_equal(%w[Codex Antigravity], sessions.map { |entry| entry['host'] })
    end
  end

  private

  def attach_antigravity(home, extra_env: {})
    write_antigravity_transcript(home, antigravity_records)
    env = { 'ANTIGRAVITY_CONVERSATION_ID' => CONVERSATION, 'ANTIGRAVITY_APP_DATA_DIR' => home }.merge(extra_env)
    pull = same_repository_pull(body([carried_session]))
    Shaka::AgentTime.attach(Shaka::AgentTimeSession.attach({ 'task_started_at' => START }, pull, env:),
                            pull)['agent_time']
  end
end
