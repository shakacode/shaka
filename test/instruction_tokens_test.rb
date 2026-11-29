# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'rbconfig'
require 'tmpdir'
require_relative '../lib/instruction_tokens'

# Fake CLIs: each spends a fixed prompt of its own, then one token per word it is sent.
module InstructionTokensFakes
  Status = Struct.new(:exitstatus) do
    def success? = exitstatus.zero?
  end
  OK = Status.new(0)
  OWN_PROMPT = { 'claude' => 100, 'codex' => 40, 'agy' => 60 }.freeze

  def counting_runner(calls = [])
    lambda do |arguments, input|
      calls << [arguments, input]
      tokens = OWN_PROMPT.fetch(arguments.first) + input.split.size
      [fake_output(arguments.first, tokens), OK]
    end
  end

  def fake_output(cli, tokens)
    case cli
    when 'claude' then claude_output(tokens)
    when 'codex' then codex_output(tokens)
    when 'agy' then agy_output(tokens)
    end
  end

  def claude_output(tokens)
    JSON.generate('usage' => { 'input_tokens' => 2, 'cache_creation_input_tokens' => tokens - 5,
                               'cache_read_input_tokens' => 3, 'output_tokens' => 4 })
  end

  def codex_output(tokens)
    [{ 'type' => 'thread.started' }, { 'type' => 'turn.completed', 'usage' => { 'input_tokens' => tokens } }]
      .map { |event| JSON.generate(event) }.join("\n")
  end

  def agy_output(tokens, **options)
    cached = options.fetch(:cached, 10)
    usage = cached ? { 'input_tokens' => tokens - cached, 'cache_read_tokens' => cached } : { 'input_tokens' => tokens }
    result = { 'status' => options.fetch(:status, 'SUCCESS'), 'num_turns' => options.fetch(:num_turns, 1),
               'usage' => usage.merge('output_tokens' => 2), 'error' => options[:error] }.compact
    agy_events(result, options.fetch(:extra_steps, [])).map { |event| JSON.generate(event) }.join("\n")
  end

  def agy_events(result, extra_steps)
    [{ 'event' => 'step_update', 'step_update' => { 'step_index' => 0, 'state' => 'DONE',
                                                    'step_type' => 'user_input' } },
     { 'event' => 'step_update', 'step_update' => { 'step_index' => 1, 'state' => 'DONE',
                                                    'step_type' => 'agent_response' } },
     *extra_steps, { 'event' => 'result', 'result' => result }]
  end

  def values(rows, *keys) = rows.map { |row| row.values_at(*keys) }
end

class InstructionTokensTest < Minitest::Test
  include InstructionTokensFakes

  def test_counts_both_revisions_without_each_cli_prompt
    rows = InstructionTokens.compare(before: 'one two', after: 'one two three', runner: counting_runner)
    closing = InstructionTokens::PROMPT.split.size

    assert_equal([['claude', 'claude-opus-5-5', 100 + closing, 2, 3, 1],
                  ['codex', 'gpt-6.1-sol', 40 + closing, 2, 3, 1],
                  ['agy', 'gemini-4-neon', 60 + closing, 2, 3, 1]],
                 values(rows, 'cli', 'model', 'cli_prompt', 'before', 'after', 'delta'))
  end

  def test_each_cli_runs_restricted_with_its_configured_model
    calls = []
    InstructionTokens.compare(before: nil, after: 'startup text', runner: counting_runner(calls))
    expected = { 'claude' => [['--model', 'claude-opus-5-5'], ['--tools', '']],
                 'codex' => [['-m', 'gpt-6.1-sol'], ['--ignore-rules', '--ignore-user-config']],
                 'agy' => [['--model', 'gemini-4-neon'], ['--effort', 'low']] }
    expected.each do |name, flags|
      pairs = calls.find { |arguments, _| arguments.first == name }.first.each_cons(2).to_a
      flags.each { |pair| assert_includes pairs, pair }
    end
  end

  def test_codex_runs_without_its_shell_apps_web_search_or_image_viewing
    arguments = InstructionTokens::CLIS.fetch('codex').arguments.call('model', 'low').each_cons(2).to_a

    %w[shell_tool unified_exec apps view_image].each { |tool| assert_includes arguments, ['--disable', tool] }
    assert_includes arguments, ['-c', 'web_search="disabled"']
  end

  def test_the_text_goes_on_stdin_never_on_the_command_line
    calls = []
    InstructionTokens.compare(before: nil, after: 'startup text', runner: counting_runner(calls))
    claude = calls.select { |arguments, _| arguments.first == 'claude' }

    assert_equal [InstructionTokens::PROMPT, "startup text\n\n#{InstructionTokens::PROMPT}"], claude.map(&:last)
    assert(calls.none? { |arguments, _| arguments.any? { |argument| argument.include?('startup') } })
  end

  def test_unchanged_text_reuses_the_head_count
    calls = []
    rows = InstructionTokens.compare(before: 'same', after: 'same', runner: counting_runner(calls))

    assert_equal([[1, 1, 0]] * 3, values(rows, 'before', 'after', 'delta'))
    assert_equal 6, calls.size
  end

  def test_missing_baseline_counts_head_only
    rows = InstructionTokens.compare(before: nil, after: 'one', runner: counting_runner)

    assert_equal([[nil, 1, nil]] * 3, values(rows, 'before', 'after', 'delta'))
  end

  def test_a_missing_cli_is_unknown_after_one_attempt
    runner = lambda do |arguments, input|
      raise Errno::ENOENT, arguments.first if %w[codex agy].include?(arguments.first)

      counting_runner.call(arguments, input)
    end
    rows = InstructionTokens.compare(before: 'a', after: 'b', runner:)

    assert_equal 0, rows.first['delta']
    assert_equal [{ 'cli' => 'codex', 'model' => 'gpt-6.1-sol', 'tokens' => 'UNKNOWN',
                    'reason' => 'codex is not installed' },
                  { 'cli' => 'agy', 'model' => 'gemini-4-neon', 'tokens' => 'UNKNOWN',
                    'reason' => 'agy is not installed' }], rows[1..]
  end

  def test_failed_runs_are_unknown_with_their_reason
    answers = { 'timeout' => [nil, nil], 'signed out' => ['', Status.new(1)], 'not json' => ['oops', OK],
                'no usage' => ['{"result":"ok"}', OK] }
    reasons = answers.values.map do |answer|
      InstructionTokens.compare(before: nil, after: 'a', runner: ->(*) { answer }).first['reason']
    end

    assert_equal ['claude timed out after 300s', 'claude did not finish successfully (exit 1)',
                  'claude reported no input token count', 'claude reported no input token count'], reasons
  end

  # The text is agent instructions; a run that acts on them reports usage for several model requests.
  def test_a_run_that_used_a_tool_counts_nothing
    runner = lambda do |arguments, _input|
      next ['{"num_turns":2,"usage":{}}', OK] if arguments.first == 'claude'
      next [agy_output(99, num_turns: 2), OK] if arguments.first == 'agy'

      tool = { 'type' => 'item.completed', 'item' => { 'type' => 'command_execution' } }
      [[codex_output(99), JSON.generate(tool)].join("\n"), OK]
    end
    rows = InstructionTokens.compare(before: nil, after: 'Run pwd.', runner:)

    assert_equal(["claude used a tool, so its count is not the text's alone",
                  "codex used a tool, so its count is not the text's alone",
                  "agy used a tool, so its count is not the text's alone"], rows.map { |row| row['reason'] })
  end

  def test_a_failed_baseline_run_keeps_the_head_count
    runner = lambda do |arguments, input|
      input.start_with?('old') ? ['', Status.new(1)] : counting_runner.call(arguments, input)
    end
    rows = InstructionTokens.compare(before: 'old text', after: 'new text', runner:)

    assert_equal(%w[claude codex agy].map do |name|
      [nil, 2, nil, "baseline not counted: #{name} did not finish successfully (exit 1)"]
    end, values(rows, 'before', 'after', 'delta', 'reason'))
  end

  def test_any_unexpected_failure_is_unknown_rather_than_raised
    rows = InstructionTokens.compare(before: nil, after: 'a', runner: ->(*) { raise IOError, 'stream closed' })

    assert_equal(['claude failed: IOError', 'codex failed: IOError', 'agy failed: IOError'],
                 rows.map { |row| row['reason'] })
  end
end

class InstructionTokensCliDetailsTest < Minitest::Test
  include InstructionTokensFakes

  def test_agy_runs_sandboxed_in_text_json_mode_without_slash_commands
    arguments = InstructionTokens::CLIS.fetch('agy').arguments.call('model', 'low')
    pairs = arguments.each_cons(2).to_a

    assert_includes pairs, ['--input-format', 'text']
    assert_includes pairs, ['--output-format', 'stream-json']
    assert_includes arguments, '--sandbox'
    assert_includes arguments, '--disable-slash-commands'
  end

  def test_agy_denies_tools_through_session_settings
    arguments = InstructionTokens::CLIS.fetch('agy').arguments.call('model', 'low')
    settings = JSON.parse(arguments.fetch(arguments.index('--settings') + 1))

    assert_equal 'request-review', settings['toolPermission']
    denied = settings.dig('permissions', 'deny')
    %w[command(*) write_file(*) read_file(*) mcp(*) read_url(*)].each { |rule| assert_includes denied, rule }
  end

  def test_agy_rejects_denied_tool_step_or_second_response_even_with_one_user_turn
    tool = { 'event' => 'step_update', 'step_update' => { 'step_index' => 2, 'state' => 'ERROR',
                                                          'step_type' => 'tool', 'tool_name' => 'run_command' } }
    second = { 'event' => 'step_update', 'step_update' => { 'step_index' => 3, 'state' => 'DONE',
                                                            'step_type' => 'agent_response' } }
    reasons = [[tool], [second]].map do |extra_steps|
      payload = agy_output(99, num_turns: 1, extra_steps:)
      InstructionTokens.compare(before: nil, after: 'Run pwd.', runner: ->(*) { [payload, OK] }).last['reason']
    end

    assert_equal(["agy used a tool, so its count is not the text's alone"] * 2, reasons)
  end

  def test_agy_rejects_indented_denied_tool_step
    tool = { 'event' => 'step_update', 'step_update' => { 'step_index' => 2, 'state' => 'ERROR',
                                                          'step_type' => 'tool', 'tool_name' => 'run_command' } }
    payload = [agy_output(99, num_turns: 1), "  #{JSON.generate(tool)}"].join("\n")
    reason = InstructionTokens.compare(before: nil, after: 'Run pwd.', runner: ->(*) { [payload, OK] }).last['reason']

    assert_equal "agy used a tool, so its count is not the text's alone", reason
  end

  def test_agy_rejects_error_status_and_negative_usage
    negative = agy_output(49, cached: -1)
    payloads = [agy_output(99, status: 'ERROR'), agy_output(99, error: 'quota exceeded'), negative]
    reasons = payloads.map do |payload|
      InstructionTokens.compare(before: nil, after: 'a', runner: ->(*) { [payload, OK] }).last['reason']
    end

    assert_equal(['agy reported no input token count'] * 3, reasons)
  end

  def test_agy_rejects_unconfirmed_turn_counts_or_missing_response_step
    missing_response = JSON.generate('event' => 'result',
                                     'result' => { 'status' => 'SUCCESS', 'num_turns' => 1,
                                                   'usage' => { 'input_tokens' => 50, 'cache_read_tokens' => 10 } })
    malformed = agy_output(99, extra_steps: [{ 'event' => 'step_update' },
                                             { 'event' => 'step_update', 'step_update' => nil }])
    payloads = [agy_output(99, num_turns: nil), agy_output(99, num_turns: 0), missing_response, malformed]
    reasons = payloads.map do |payload|
      InstructionTokens.compare(before: nil, after: 'a', runner: ->(*) { [payload, OK] }).last['reason']
    end

    assert_equal(['agy reported no input token count'] * 4, reasons)
  end

  def test_agy_rejects_unindexed_done_responses
    unindexed = { 'event' => 'step_update', 'step_update' => { 'state' => 'DONE', 'step_type' => 'agent_response' } }
    result = { 'event' => 'result', 'result' => { 'status' => 'SUCCESS', 'num_turns' => 1,
                                                  'usage' => { 'input_tokens' => 50, 'cache_read_tokens' => 10 } } }
    reasons = [[unindexed, result], [unindexed, unindexed, result]].map do |lines|
      payload = lines.map { |line| JSON.generate(line) }.join("\n")
      InstructionTokens.compare(before: nil, after: 'a', runner: ->(*) { [payload, OK] }).last['reason']
    end

    assert_equal(['agy reported no input token count'] * 2, reasons)
  end

  def test_agy_deduplicates_repeated_done_updates_for_one_valid_step_index
    duplicate = { 'event' => 'step_update', 'step_update' => { 'step_index' => 1, 'state' => 'DONE',
                                                               'step_type' => 'agent_response' } }
    runner = ->(_args, input) { [agy_output(60 + input.split.size, extra_steps: [duplicate]), OK] }

    assert_equal 2, InstructionTokens.compare(before: nil, after: 'one two', runner:).last['after']
  end

  def test_agy_handles_omitted_cache_read_tokens
    runner = lambda do |arguments, input|
      next counting_runner.call(arguments, input) unless arguments.first == 'agy'

      [agy_output(60 + input.split.size, cached: nil), OK]
    end
    row = InstructionTokens.compare(before: nil, after: 'one two', runner:).last

    assert_equal [2, 60 + InstructionTokens::PROMPT.split.size], row.values_at('after', 'cli_prompt')
  end

  # A second answer is a second model request. Codex repeats the id key in a web search item.
  def test_a_codex_run_with_a_second_answer_or_a_web_search_counts_nothing
    answer = JSON.generate('type' => 'item.completed', 'item' => { 'type' => 'agent_message' })
    search = '{"type":"item.completed","item":{"id":"item_1","type":"web_search","id":"exec-1"}}'
    reasons = [[answer, answer], [search]].map do |lines|
      runner = ->(_arguments, _input) { [[codex_output(99), *lines].join("\n"), OK] }
      InstructionTokens.compare(before: nil, after: 'Search the web.', runner:)[1]['reason']
    end

    assert_equal(["codex used a tool, so its count is not the text's alone"] * 2, reasons)
  end

  def test_subprocess_runner_clears_parent_antigravity_conversation_id
    Dir.mktmpdir do |dir|
      saved = ENV.fetch('ANTIGRAVITY_CONVERSATION_ID', nil)
      ENV['ANTIGRAVITY_CONVERSATION_ID'] = '11111111-1111-4111-8111-111111111111'
      stdout, status = InstructionTokens.send(:run, [RbConfig.ruby, '-e', 'print ENV["ANTIGRAVITY_CONVERSATION_ID"]'],
                                              'ok', dir)
      assert_predicate status, :success?
      assert_equal '', stdout
    ensure
      ENV['ANTIGRAVITY_CONVERSATION_ID'] = saved
    end
  end
end
