# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'tmpdir'
require 'shaka/usage/agent_time_session'

# Synthetic Claude Code, Codex, and Antigravity transcripts for agent-time tests.
module AgentTimeFixture
  SESSION = '01234567-89ab-cdef-0123-456789abcdef'
  CONVERSATION = '00000000-0000-4000-8000-000000000093'
  START = Time.utc(2026, 11, 8, 10)

  private

  def summarize(records, since: nil)
    Dir.mktmpdir do |directory|
      path = File.join(directory, 'session.jsonl')
      File.write(path, records.map { |record| JSON.generate(record) }.join("\n"))
      Shaka::AgentTimeSession.summarize(Shaka::AgentTimeReader.read(path, since:))
    end
  end

  def claude_records
    [user('10:00:00', 'Do the task'),
     tool_use('10:01:00', 't1', 'Bash', 'bin/validate'), result('10:03:00', 't1'),
     tool_use('10:04:00', 'q1', 'AskUserQuestion'), result('10:05:00', 'q1'),
     tool_use('10:06:00', 'r1', 'Read'), tool_use('10:06:00', 'r2', 'Grep'),
     result('10:06:20', 'r1'), result('10:06:30', 'r2'),
     assistant('10:10:00', 'end_turn'), { 'type' => 'system', 'timestamp' => '2026-11-08T10:59:00Z' },
     assistant('11:00:00', nil), assistant('11:01:00', 'end_turn')]
  end

  def at(clock) = "2026-11-08T#{clock}Z"
  def user(clock, text) = { 'type' => 'user', 'timestamp' => at(clock), 'message' => { 'content' => text } }

  def assistant(clock, stop)
    { 'type' => 'assistant', 'timestamp' => at(clock),
      'message' => { 'stop_reason' => stop, 'content' => [{ 'type' => 'text', 'text' => 'ok' }] } }
  end

  def tool_use(clock, id, name, command = nil)
    { 'type' => 'assistant', 'timestamp' => at(clock),
      'message' => { 'content' => [{ 'type' => 'tool_use', 'id' => id, 'name' => name,
                                     'input' => { 'command' => command }.compact }] } }
  end

  def result(clock, id)
    { 'type' => 'user', 'timestamp' => at(clock),
      'message' => { 'content' => [{ 'type' => 'tool_result', 'tool_use_id' => id }] } }
  end

  def in_message(record, id) = record.merge('message' => record['message'].merge('id' => id))

  def codex(time, type, payload) = { 'timestamp' => time, 'type' => type, 'payload' => payload }

  def codex_call(clock, id, command)
    codex(at(clock), 'response_item', 'type' => 'function_call', 'call_id' => id, 'name' => 'exec_command',
                                      'arguments' => JSON.generate('cmd' => command))
  end

  def codex_output(clock, id) = codex(at(clock), 'response_item', 'type' => 'function_call_output', 'call_id' => id)

  def write_transcript(home, records)
    directory = File.join(home, 'projects', 'project')
    FileUtils.mkdir_p(directory)
    lines = records.map { |record| JSON.generate(record.merge('sessionId' => SESSION)) }
    File.join(directory, "#{SESSION}.jsonl").tap { |path| File.write(path, lines.join("\n")) }
  end

  def carried_session
    { 'id' => 'f' * 16, 'host' => 'Codex',
      'active_ms' => 1, 'model_ms' => 1, 'waiting_ms' => 0, 'between_turns_ms' => 0, 'tools' => {} }
  end

  def body(sessions)
    "<!-- shaka:begin -->\n#{Shaka::AgentTime.hidden(sessions)}\n<!-- shaka:end -->"
  end

  def region(text) = "<!-- shaka:begin -->\n#{text}\n<!-- shaka:end -->"

  def same_repository_pull(text)
    repo = { 'repo' => { 'full_name' => 'shakacode/shaka' } }
    { 'body' => text, 'head' => repo, 'base' => repo }
  end
end

# Synthetic Antigravity transcripts for agent-time tests.
module AntigravityAgentTimeFixture
  include AgentTimeFixture

  private

  def ag_step(index, type, clock, **fields)
    { 'step_index' => index, 'source' => type == 'USER_INPUT' ? 'USER_EXPLICIT' : 'MODEL',
      'type' => type, 'status' => 'DONE', 'created_at' => at(clock), **fields }
  end

  def ag_user(index, clock, source: 'USER_EXPLICIT')
    ag_step(index, 'USER_INPUT', clock, 'source' => source, 'content' => 'SENSITIVE-PROMPT')
  end

  def ag_planner(index, clock, *calls)
    extra = calls.empty? ? {} : { 'tool_calls' => calls }
    ag_step(index, 'PLANNER_RESPONSE', clock, 'model' => 'gemini-4-neon-high',
                                              'thinking' => 'SENSITIVE-THINKING', **extra)
  end

  def ag_tool(name, **args) = { 'name' => name, 'args' => args }
  def ag_cmd(command) = ag_tool('run_command', 'CommandLine' => JSON.generate(command))

  def ag_generic(index, clock, completed = nil)
    header = completed ? "Created At: #{at(clock)}\nCompleted At: #{at(completed)}\n" : ''
    ag_step(index, 'GENERIC', clock, 'content' => "#{header}SENSITIVE-TOOL-OUTPUT")
  end

  def ag_checkpoint(index, clock) = ag_step(index, 'CHECKPOINT', clock, 'content' => 'SENSITIVE-SUMMARY')

  def antigravity_records
    [*antigravity_first_turn, ag_step(9, 'SYSTEM', '10:59:00'),
     ag_planner(10, '11:00:00', ag_tool('read_file')), ag_generic(11, '11:00:10', '11:00:20'),
     ag_planner(12, '11:01:00')]
  end

  def antigravity_first_turn
    [ag_user(0, '10:00:00'), ag_planner(1, '10:00:00', ag_cmd('bin/validate')), ag_generic(2, '10:01:00', '10:03:00'),
     ag_planner(3, '10:03:00', ag_tool('ask_question')), ag_generic(4, '10:04:00', '10:05:00'),
     ag_planner(5, '10:05:00', ag_tool('read_file'), ag_tool('edit_file')),
     ag_generic(6, '10:06:00', '10:06:20'), ag_generic(7, '10:06:00', '10:06:30'), ag_planner(8, '10:10:00')]
  end

  def write_antigravity_transcript(home, records)
    path = File.join(home, 'brain', CONVERSATION, '.system_generated', 'logs', 'transcript.jsonl')
    FileUtils.mkdir_p(File.dirname(path))
    lines = records.map { |record| record.is_a?(String) ? record : JSON.generate(record) }
    File.write(path, "#{lines.join("\n")}\n")
    path
  end

  def summarize_raw(lines, since: nil)
    Dir.mktmpdir do |directory|
      path = File.join(directory, 'transcript.jsonl')
      File.write(path, lines.map { |line| line.is_a?(String) ? line : JSON.generate(line) }.join("\n"))
      Shaka::AgentTimeSession.summarize(Shaka::AgentTimeReader.read(path, since:))
    end
  end
end
