# frozen_string_literal: true

require_relative 'test_helper'
require 'json'

module UsageFixture
  COMMAND = SHAKA_COMMAND
  COMMIT = 'a' * 40
  THREAD = '00000000-0000-0000-0000-000000000001'
  NATIVE_OPENAI = <<~TABLE.chomp
    | Metric | openai |
    | --- | --- |
    | Provider | openai |
    | Configured model | gpt-test |
    | Routed model | UNKNOWN |
    | Effort | high |
    | Input | 100 |
    | Cached input | 40 |
    | Output | 20 |
    | Reasoning output | 5 |
    | Cache writes | UNKNOWN |
    | Native total | UNKNOWN |
  TABLE

  private

  def context(turn)
    { type: 'turn_context', payload: { turn_id: turn, model: 'gpt-test', effort: 'high' } }
  end

  def usage(response, turn, input)
    { type: 'token_usage_record', timestamp: '2026-09-14T12:00:00Z',
      payload: { response_id: response, turn_id: turn,
                 usage: { input_tokens: input, cached_input_tokens: 40,
                          output_tokens: 20, reasoning_output_tokens: 5 },
                 thread_token_usage: { input_tokens: 9999 } } }
  end

  def run_report(records, *, **options)
    Dir.mktmpdir do |directory|
      file = write_records(directory, records, options)
      environment = host_environment(directory).merge(options.fetch(:environment, {}))
      sources = options[:discover] ? [] : ['--file', file] * options.fetch(:copies, 1)
      output, error, status = Open3.capture3(environment, *COMMAND, 'usage', *sources, '--commit', COMMIT,
                                             '--contribution', options[:contribution] || 'implementation', *)
      assert_predicate status, :success?, error
      output
    end
  end

  def host_environment(directory)
    { 'PI_CODING_AGENT' => nil, 'CODEX_HOME' => directory, 'CODEX_THREAD_ID' => THREAD,
      'CLAUDE_CODE_SESSION_ID' => nil, 'CURSOR_CONVERSATION_ID' => nil }
  end

  def write_records(directory, records, options)
    folder = File.join(directory, 'sessions', '2026', '09', '14')
    FileUtils.mkdir_p(folder)
    file = File.join(folder, "rollout-#{THREAD}.jsonl")
    metadata = { type: 'session_meta', payload: { id: options.fetch(:identity, THREAD), model_provider: 'openai',
                                                  cli_version: '0.154.0-alpha.6.2' } }
    metadata = options.fetch(:metadata, metadata)
    File.write(file, "#{[metadata, *records].map { |record| JSON.generate(record) }.join("\n")}\n")
    File.write(file, options.fetch(:raw_tail, ''), mode: 'a')
    file
  end

  def priced_context(turn, model, effort: 'high')
    context(turn).tap { |setting| setting[:payload].merge!(model: model, effort: effort) }
  end

  def priced_usage(id, turn, input, **tokens)
    usage(id, turn, input).tap do |response|
      response[:payload][:usage].merge!(cached_input_tokens: tokens.fetch(:cached, 0),
                                        cache_write_input_tokens: tokens.fetch(:writes, 0),
                                        output_tokens: tokens.fetch(:output, 20), reasoning_output_tokens: 0)
    end
  end
end
