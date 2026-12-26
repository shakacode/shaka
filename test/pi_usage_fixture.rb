# frozen_string_literal: true

require_relative 'test_helper'
require 'json'

module PiUsageFixture
  COMMAND = SHAKA_COMMAND
  COMMIT = 'a' * 40
  SESSION = '00000000-0000-4000-8000-000000000003'
  CLEAR = { 'PI_CODING_AGENT' => nil, 'PI_SESSION_ID' => nil, 'PI_SESSION_FILE' => nil,
            'CODEX_THREAD_ID' => nil, 'CLAUDE_CODE_SESSION_ID' => nil,
            'CURSOR_CONVERSATION_ID' => nil, 'OPENCODE_SESSION_ID' => nil }.freeze
  OLD_TURN = '33333333'
  ABANDONED_TURN = '55555555'
  CURRENT_TURN = '99999999'
  OLD_ROUTE = %w[observed-old configured-old routed-old].freeze
  ABANDONED_ROUTE = %w[observed-abandoned configured-abandoned routed-abandoned].freeze
  CURRENT_ROUTE = %w[observed-new configured-new routed-new].freeze
  REDACTED_OUTPUT = /800|900|SENSITIVE|response-|private-call|#{Regexp.escape(SESSION)}/

  private

  def header(identity = SESSION, version: 3)
    { type: 'session', version: version, id: identity, timestamp: '2026-09-17T08:00:00.000Z',
      cwd: '/private/SENSITIVE-PATH' }
  end

  def entry(type, id, parent, **fields)
    { type: type, id: id, parentId: parent, timestamp: '2026-09-17T08:00:00.000Z', **fields }
  end

  def user(id, parent)
    entry('message', id, parent,
          message: { role: 'user', content: 'SENSITIVE-PROMPT', timestamp: 1_789_632_000_000 })
  end

  def assistant(id, parent, response, input, route)
    entry('message', id, parent,
          message: { role: 'assistant', responseId: response, provider: route[0], model: route[1],
                     responseModel: route[2], content: [{ type: 'text', text: 'SENSITIVE-RESPONSE' }],
                     timestamp: 1_789_632_000_000,
                     usage: { input: input, output: 20, cacheRead: 40, cacheWrite: 7,
                              reasoning: 5, totalTokens: input + 67,
                              cost: { total: input / 1_000_000.0 } } })
  end

  def branched_session
    [header, *old_branch, *abandoned_branch, *current_branch]
  end

  def old_branch
    [entry('model_change', '11111111', nil, provider: 'selected-old', modelId: 'configured-old'),
     entry('thinking_level_change', '22222222', '11111111', thinkingLevel: 'high'),
     user(OLD_TURN, '22222222'), assistant('44444444', OLD_TURN, 'response-old', 900, OLD_ROUTE)]
  end

  def abandoned_branch
    [user(ABANDONED_TURN, '44444444'),
     assistant('66666666', ABANDONED_TURN, 'response-abandoned', 800, ABANDONED_ROUTE)]
  end

  def current_branch
    [entry('model_change', '77777777', '44444444', provider: 'selected-new', modelId: 'configured-new'),
     entry('thinking_level_change', '88888888', '77777777', thinkingLevel: 'low'), user(CURRENT_TURN, '88888888'),
     assistant('aaaaaaaa', CURRENT_TURN, 'response-current-1', 100, CURRENT_ROUTE), tool_result,
     assistant('cccccccc', 'bbbbbbbb', 'response-current-2', 200, CURRENT_ROUTE)]
  end

  def tool_result
    entry('message', 'bbbbbbbb', 'aaaaaaaa',
          message: { role: 'toolResult', toolCallId: 'private-call', toolName: 'bash',
                     content: [{ type: 'text', text: 'SENSITIVE-TOOL-OUTPUT' }], isError: false,
                     timestamp: 1_789_632_000_000 })
  end

  def write_session(directory, records, name: 'session.jsonl', raw_tail: '')
    file = File.join(directory, name)
    File.write(file, "#{records.map { |record| JSON.generate(record) }.join("\n")}\n#{raw_tail}")
    file
  end

  def capture_report(*, environment: {})
    Open3.capture3(CLEAR.merge(environment), *COMMAND, 'usage', '--commit', COMMIT,
                   '--contribution', 'implementation', *)
  end

  def report(*, environment: {})
    output, error, status = capture_report(*, environment: environment)
    assert_predicate status, :success?, error
    output
  end

  def discovered(file, identity: SESSION, extra: {})
    report(environment: { 'PI_CODING_AGENT' => 'true', 'PI_SESSION_ID' => identity,
                          'PI_SESSION_FILE' => file, **extra })
  end

  def assert_active_rows(output)
    assert_metric output, 'Input', 900, 300
    assert_metric output, 'Native total', 967, 434
    assert_includes output, '3 responses'
    refute_match(/800|abandoned/, without_usage_identity(output))
  end

  def assert_current_row(output)
    assert_metric output, 'Provider', 'observed-new'
    assert_metric output, 'Input', 300
    assert_metric output, 'Native total', 434
  end

  def assert_pi_cost(output, *amounts)
    assert_metric output, 'USD estimate', *amounts
    refute_includes output, 'Credits estimate'
    refute_includes output, 'cursor.com'
    refute_includes output, '2026-09-16'
  end

  def assert_unavailable(file)
    output = report('--host', 'pi', '--file', file, '--all-turns')
    assert_includes output, 'Responses: UNKNOWN'
    assert_includes output, 'Unreadable or unidentifiable records'
    refute_match(/999|SENSITIVE|deadbeef/, without_usage_identity(output))
  end
end

module PiUsageMutationFixture
  private

  def forked_records(without_response_ids)
    original = Marshal.load(Marshal.dump(branched_session))
    forked = Marshal.load(Marshal.dump(branched_session))
    forked[0] = header('forked-session')
    [original, forked].each { |records| remove_response_ids(records) } if without_response_ids
    [original, forked]
  end

  def fork_report(directory, without_response_ids)
    original, forked = forked_records(without_response_ids)
    first = write_session(directory, original, name: 'first.jsonl')
    second = write_session(directory, forked, name: 'forked.jsonl')
    report('--host', 'pi', '--file', first, '--file', second, '--all-turns')
  end

  def remove_response_ids(records)
    records.each { |record| record[:message]&.delete(:responseId) }
  end

  def current_messages(records)
    records.filter_map { |record| record[:message] }
           .select { |message| message[:model] == 'configured-new' }
  end

  def remove_optional_evidence(records)
    messages = current_messages(records)
    messages.each { |message| message.delete(:responseModel) }
    messages.first[:usage].delete(:reasoning)
    messages.last[:usage][:reasoning] = nil
  end

  def set_native_cost(records, cost)
    usage = records.last[:message][:usage]
    cost.nil? ? usage.delete(:cost) : usage[:cost] = { total: cost }
  end
end
