# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'json'

module ClaudeUsageFixture
  COMMAND = SHAKA_COMMAND
  COMMIT = 'a' * 40
  SESSION = '00000000-0000-4000-8000-000000000002'
  NO_HOST = { 'PI_CODING_AGENT' => nil, 'CODEX_THREAD_ID' => nil, 'CLAUDE_CODE_SESSION_ID' => nil,
              'CURSOR_CONVERSATION_ID' => nil }.freeze
  PRINT_USAGE = { input_tokens: 100, cache_read_input_tokens: 40, cache_creation_input_tokens: 7,
                  output_tokens: 20, output_tokens_details: { thinking_tokens: 5 }, speed: 'standard',
                  server_tool_use: { web_search_requests: 0 },
                  cache_creation: { ephemeral_5m_input_tokens: 3, ephemeral_1h_input_tokens: 4 } }.freeze

  private

  def prompt(turn, text = 'SENSITIVE-PROMPT')
    { type: 'user', sessionId: SESSION, promptId: turn, message: { role: 'user', content: text } }
  end

  def reply(id, input, output: 20, model: 'claude-test', usage: {})
    { type: 'assistant', sessionId: SESSION, version: '2.1.270', effort: 'high', timestamp: '2026-09-14T12:00:00Z',
      message: { id: id, model: model, content: [{ type: 'text', text: 'SENSITIVE-OUTPUT' }],
                 usage: { input_tokens: input, cache_read_input_tokens: 40, cache_creation_input_tokens: 7,
                          output_tokens: output,
                          output_tokens_details: { thinking_tokens: 5 } }.merge(usage) } }
  end

  def priced_reply(id, input, **overrides)
    reply(id, input, model: 'claude-opus-5',
                     usage: { speed: 'standard', server_tool_use: { web_search_requests: 0 },
                              cache_creation: { ephemeral_5m_input_tokens: 3,
                                                ephemeral_1h_input_tokens: 4 } }, **overrides)
  end

  def transcript(directory, name, records, project: 'repo')
    path = File.join(directory, 'projects', project, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#{records.map { |record| JSON.generate(record) }.join("\n")}\n")
    path
  end

  def print_result_file(directory, extra = {})
    path = File.join(directory, 'review.json')
    payload = { type: 'result', subtype: 'success', is_error: false, session_id: SESSION,
                result: 'SENSITIVE-REVIEW-PROSE', usage: PRINT_USAGE,
                modelUsage: { 'claude-opus-5[1m]' => { 'canonicalModel' => 'claude-opus-5' } } }
    File.write(path, JSON.generate(payload.merge(extra)))
    path
  end

  def report(*, environment: {})
    output, error, status = Open3.capture3(NO_HOST.merge(environment), *COMMAND, 'usage', '--commit', COMMIT,
                                           '--contribution', 'implementation', *)
    assert_predicate status, :success?, error
    output
  end

  def discovered(directory)
    report(environment: { 'CLAUDE_CODE_SESSION_ID' => SESSION, 'CLAUDE_CONFIG_DIR' => directory })
  end
end
