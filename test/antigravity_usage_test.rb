# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'shaka/publication/text'
require 'shaka/usage/antigravity_usage'

module AntigravityUsageFixture
  COMMAND = SHAKA_COMMAND
  COMMIT = 'a' * 40
  CONVERSATION = '00000000-0000-4000-8000-000000000005'
  SUBAGENT_ONE = '00000000-0000-4000-8000-000000000006'
  SUBAGENT_TWO = '00000000-0000-4000-8000-000000000007'
  GRANDCHILD = '00000000-0000-4000-8000-000000000008'
  CLEAR = { 'ANTIGRAVITY_CONVERSATION_ID' => nil, 'ANTIGRAVITY_APP_DATA_DIR' => nil, 'CODEX_THREAD_ID' => nil,
            'CLAUDE_CODE_SESSION_ID' => nil, 'CURSOR_CONVERSATION_ID' => nil, 'OPENCODE_SESSION_ID' => nil,
            'PI_CODING_AGENT' => nil }.freeze
  REDACTED_OUTPUT = /SENSITIVE|#{Regexp.union(CONVERSATION, SUBAGENT_ONE, SUBAGENT_TWO, GRANDCHILD)}|brain/

  private

  def step(index, type, second, **fields)
    { step_index: index, source: type == 'USER_INPUT' ? 'USER_EXPLICIT' : 'MODEL', type: type, status: 'DONE',
      created_at: "2026-11-22T16:57:#{second}Z", **fields }
  end

  def prompt(index, second) = step(index, 'USER_INPUT', second, content: 'SENSITIVE-PROMPT')

  def response(index, second, input, model: 'gemini-4-argon-high', **fields)
    step(index, 'PLANNER_RESPONSE', second, model: model, input_tokens: input, cache_read_tokens: 40,
                                            output_tokens: 20, content: 'SENSITIVE-RESPONSE', **fields).compact
  end

  # A step that is not a model response, even if it ever carried a counter key.
  def tool_output(index, second) = step(index, 'GENERIC', second, content: 'SENSITIVE-TOOL-OUTPUT', input_tokens: nil)

  def system_message(index, second)
    step(index, 'SYSTEM_MESSAGE', second, source: 'SYSTEM', content: 'SENSITIVE-SYSTEM-MESSAGE')
  end

  def subagent_call(role: 'research')
    { name: 'invoke_subagent',
      args: { TypeName: role, Role: "SENSITIVE-#{role}", Prompt: 'SENSITIVE-SUBAGENT-PROMPT' } }
  end

  def subagent_created(index, second, child_id)
    uri = "file:///SENSITIVE/brain/#{child_id}/.system_generated/logs/transcript.jsonl"
    body = "Created At: 2026-11-22T16:57:#{second}Z\nCreated the following subagent:\n" \
           "{\n  \"conversationId\":  \"#{child_id}\",\n  \"logAbsoluteUri\":  \"#{uri}\"\n}\n" \
           'SENSITIVE-SUBAGENT-RESULT'
    step(index, 'GENERIC', second, content: body)
  end

  def multi_turn_with_subagents
    [prompt(0, '10'), response(1, '11', 900, model: 'gemini-4-argon-low', tool_calls: [subagent_call]),
     subagent_created(2, '12', SUBAGENT_ONE),
     prompt(3, '20'), response(4, '21', 300, tool_calls: [subagent_call(role: 'browser')]),
     subagent_created(5, '22', SUBAGENT_TWO)]
  end

  def single_spawn(child_id = SUBAGENT_ONE)
    [prompt(0, '10'), response(1, '11', 300, tool_calls: [subagent_call]), subagent_created(2, '12', child_id)]
  end

  def child_transcript(second, input, model: 'gemini-4-argon-high', **fields)
    [system_message(0, second), response(1, second, input, model:, **fields)]
  end

  def child_path(home, conversation)
    path = File.join(home, 'brain', conversation, '.system_generated', 'logs', 'transcript.jsonl')
    FileUtils.mkdir_p(File.dirname(path))
    path
  end

  def assert_subagent_gap(output)
    assert_includes output, '1 responses'
    assert_metric output, 'Input', 300
    assert_includes output, 'Gaps: Unreadable or missing subagent transcript.'
  end

  def assert_since_time_refused(file)
    _out, error, status = capture_report('--host', 'antigravity', '--file', file,
                                         '--since-time', '2026-11-22T16:57:10Z')
    refute_predicate status, :success?
    assert_includes error, '--since-time cannot scope incomplete native sources'
  end

  # The step Antigravity writes when it compacts a conversation: counters, but no model.
  def checkpoint(index, second)
    step(index, 'CHECKPOINT', second, input_tokens: 500, cache_read_tokens: 60, output_tokens: 70,
                                      content: 'SENSITIVE-SUMMARY')
  end

  def two_turns
    [prompt(0, '10'), response(1, '11', 900, model: 'gemini-4-argon-low'),
     prompt(2, '20'), response(3, '21', 100), tool_output(4, '22'), response(5, '23', 200)]
  end

  def write_transcript(home, records, conversation: CONVERSATION)
    file = File.join(home, 'brain', conversation, '.system_generated', 'logs', 'transcript.jsonl')
    FileUtils.mkdir_p(File.dirname(file))
    lines = records.map { |record| record.is_a?(String) ? record : JSON.generate(record) }
    File.write(file, "#{lines.join("\n")}\n")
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

  def release_reader(pipe)
    sleep 5
    File.open(pipe, File::WRONLY | File::NONBLOCK) { nil }
  rescue SystemCallError
    nil
  end

  def session(home) = { 'ANTIGRAVITY_CONVERSATION_ID' => CONVERSATION, 'ANTIGRAVITY_APP_DATA_DIR' => home }

  def explicit(file, *) = report('--host', 'antigravity', '--file', file, *)
end

class AntigravityUsageTest < Minitest::Test
  include AntigravityUsageFixture
  include MetricAssert

  def test_detects_antigravity_and_reports_the_latest_turn
    Dir.mktmpdir do |home|
      write_transcript(home, two_turns)
      output = report(environment: session(home))
      assert_latest_turn(output)
      assert_includes output, '2 responses'
      assert_includes output, 'Source selection: host context'
      assert_includes output, 'latest user turn of the conversation'
      refute_match(REDACTED_OUTPUT, without_usage_identity(output))
    end
  end

  def test_a_transcript_without_models_keeps_its_tokens
    Dir.mktmpdir do |home|
      output = explicit(write_transcript(home, [prompt(0, '10'), response(1, '11', 300, model: nil)]))
      assert_metric output, 'Configured model', 'UNKNOWN'
      assert_metric output, 'Effort', 'UNKNOWN'
      assert_metric output, 'Input', 300
    end
  end

  # The transcript records no cache writes, which Anthropic bills separately, so a Claude
  # model names no provider here and stays unpriced.
  def test_a_claude_model_stays_unpriced
    Dir.mktmpdir do |home|
      records = [prompt(0, '10'), response(1, '11', 300, model: 'claude-sonnet-5-5-low')]
      output = explicit(write_transcript(home, records))
      assert_metric output, 'Provider', 'UNKNOWN'
      assert_metric output, 'Effort', 'low'
      assert_metric output, 'USD estimate', 'UNKNOWN'
      assert_includes output, 'Unsupported provider or configured model'
      refute_includes output, 'Cache-exclusive input is unpriced'
      refute_includes output, 'Anthropic API list prices'
    end
  end

  # A PR's usage table is built from the JSON record, not the Markdown report.
  def test_the_json_record_carries_the_google_price
    Dir.mktmpdir do |home|
      document = JSON.parse(explicit(write_transcript(home, two_turns), '--format', 'json'))
      column = document.fetch('columns').first
      assert_equal 'google', column['provider']
      assert_equal '$0.001008', column['usd']
      assert_includes document.to_s, 'Google Gemini API paid-tier list prices'
    end
  end

  def test_a_usage_header_names_google_like_other_providers
    header = Shaka::PublicationText.identity('agent' => 'Antigravity', 'provider' => 'google',
                                             'model' => 'gemini-4-argon-high', 'effort' => 'high')
    assert_includes header, ' · Google · '
  end

  def test_a_model_id_without_an_effort_segment_reports_no_effort
    Dir.mktmpdir do |home|
      records = [prompt(0, '10'), response(1, '11', 300, model: 'tuned-gateway-model')]
      output = explicit(write_transcript(home, records))
      assert_metric output, 'Configured model', 'tuned-gateway-model'
      assert_metric output, 'Effort', 'UNKNOWN'
    end
  end

  def test_a_model_id_that_publication_refuses_supplies_no_model_or_effort
    Dir.mktmpdir do |home|
      ['www.example.test-high', 'vendor/model-high', "#{'m' * 80}-high", 'UNKNOWN'].each do |model|
        output = explicit(write_transcript(home, [prompt(0, '10'), response(1, '11', 300, model: model)]))
        assert_metric output, 'Configured model', 'UNKNOWN'
        assert_metric output, 'Effort', 'UNKNOWN'
        assert_metric output, 'Input', 300
      end
    end
  end

  def test_an_empty_marker_leaves_another_host_selected
    Dir.mktmpdir do |home|
      environment = { 'ANTIGRAVITY_CONVERSATION_ID' => '', 'CLAUDE_CODE_SESSION_ID' => 'outer-claude-session',
                      'CLAUDE_CONFIG_DIR' => home }
      assert_includes report(environment: environment), 'Claude Code source versions'
    end
  end

  def test_mixed_host_context_requires_an_explicit_host
    Dir.mktmpdir do |home|
      write_transcript(home, two_turns)
      environment = session(home).merge('CLAUDE_CODE_SESSION_ID' => 'outer-claude-session')
      output, error, status = capture_report(environment: environment)
      refute_predicate status, :success?
      assert_empty output
      assert_includes error, 'invalid options'
      assert_latest_turn(report('--host', 'antigravity', environment: environment))
    end
  end

  private

  def assert_latest_turn(output)
    assert_metric output, 'Provider', 'google'
    assert_metric output, 'Configured model', 'gemini-4-argon-high'
    assert_metric output, 'Routed model', 'UNKNOWN'
    assert_metric output, 'Effort', 'high'
    assert_metric output, 'Input', 300
    assert_metric output, 'Cached input', 80
    assert_metric output, 'Output', 40
    assert_metric output, 'Reasoning output', 'UNKNOWN'
    assert_metric output, 'Cache writes', 'UNKNOWN'
    # Gemini 4 Argon before December 1, 2026: 300 input at $2, 80 cache reads at $0.10, 40 output at $10.
    assert_metric output, 'USD estimate', '$0.001008'
  end
end

class AntigravityTurnSelectionTest < Minitest::Test
  include AntigravityUsageFixture
  include MetricAssert

  def test_all_turns_and_explicit_turns_select_by_user_input_step
    Dir.mktmpdir do |home|
      file = write_transcript(home, two_turns)
      all = explicit(file, '--all-turns')
      assert_includes all, '3 responses'
      assert_metric all, 'Input', 900, 300
      assert_metric all, 'Effort', 'low', 'high'
      assert_metric explicit(file, '--turn', '0'), 'Input', 900
    end
  end

  def test_a_mistyped_turn_names_the_field_to_use
    Dir.mktmpdir do |home|
      _output, error, status = capture_report('--host', 'antigravity', '--file', write_transcript(home, two_turns),
                                              '--turn', '7')
      refute_predicate status, :success?
      assert_includes error,
                      'antigravity turns use the USER_INPUT step_index (conversation_id for agy print JSON) field'
    end
  end

  # Break: a compaction's own unpriced row labelled a PR's whole implementation cost as missing.
  def test_a_compaction_is_priced_as_the_model_before_it_and_says_so
    Dir.mktmpdir do |home|
      output = explicit(write_transcript(home, [prompt(0, '10'), response(1, '11', 300), checkpoint(2, '12'),
                                                tool_output(3, '13'), response(4, '14', 100)]))
      assert_includes output, '3 responses'
      # 900 input at $2, 140 cache reads at $0.10, 110 output at $10.
      { 'Configured model' => 'gemini-4-argon-high', 'Input' => 900, 'Cached input' => 140, 'Output' => 110,
        'USD estimate' => '$0.002914' }.each { |name, value| assert_metric output, name, value }
      assert_includes output, Shaka::AntigravityCompaction::NOTE
      refute_match(REDACTED_OUTPUT, without_usage_identity(output))
    end
  end

  # The model comes from the whole conversation, not only the selected turn.
  def test_a_compaction_that_opens_a_turn_takes_the_earlier_turns_model
    Dir.mktmpdir do |home|
      file = write_transcript(home, [prompt(0, '10'), response(1, '11', 300, model: 'gemini-4-argon-low'),
                                     prompt(2, '20'), checkpoint(3, '21'), response(4, '22', 100)])
      assert_metric explicit(file), 'Effort', 'low', 'high'
      document = JSON.parse(explicit(file, '--format', 'json'))
      assert_includes document.dig('record', 'note'), Shaka::AntigravityCompaction::NOTE
    end
  end

  def test_a_compaction_without_an_earlier_model_stays_unpriced
    Dir.mktmpdir do |home|
      [[], [response(1, '11', 300, model: nil)]].each do |earlier|
        output = explicit(write_transcript(home, [prompt(0, '10'), *earlier, checkpoint(2, '12')]))
        assert_metric output, 'Configured model', 'UNKNOWN'
        assert_metric output, 'USD estimate', 'UNKNOWN'
        refute_includes output, Shaka::AntigravityCompaction::NOTE
      end
    end
  end

  # Review attribution must still see that a compaction names no model.
  def test_the_transcript_itself_still_reports_no_model_for_a_compaction
    step = JSON.parse(JSON.generate(checkpoint(2, '12')))
    assert_nil Shaka::AntigravityTranscript.model(step)
  end

  def test_a_second_transcript_is_refused
    Dir.mktmpdir do |home|
      file = write_transcript(home, two_turns)
      output, error, status = capture_report('--host', 'antigravity', '--file', file, '--file', file)
      refute_predicate status, :success?
      assert_empty output
      assert_includes error, 'Antigravity usage reads one transcript per run'
    end
  end

  def test_a_step_written_again_keeps_its_place_and_its_last_line
    Dir.mktmpdir do |home|
      rewritten = [*two_turns, prompt(0, '40'), response(1, '41', 950, model: 'gemini-4-argon-low')]
      file = write_transcript(home, rewritten)
      assert_metric explicit(file), 'Input', 300
      assert_metric explicit(file, '--all-turns'), 'Input', 950, 300
    end
  end

  def test_since_time_keeps_responses_from_the_cutoff_second
    Dir.mktmpdir do |home|
      output = explicit(write_transcript(home, two_turns), '--since-time', '2026-11-22T16:57:21.500Z')
      assert_includes output, '2 responses'
      assert_metric output, 'Input', 300
    end
  end

  def test_a_max_effort_suffix_is_parsed_and_priced
    Dir.mktmpdir do |home|
      records = [prompt(0, '10'), response(1, '11', 300, model: 'gemini-4-argon-max')]
      output = explicit(write_transcript(home, records))
      assert_metric output, 'Configured model', 'gemini-4-argon-max'
      assert_metric output, 'Effort', 'max'
      assert_metric output, 'USD estimate', '$0.000804'
    end
  end

  def test_app_data_directory_with_newline_still_reads_parent_usage
    Dir.mktmpdir do |root|
      nested = File.join(root, "line1\nline2")
      output = explicit(write_transcript(nested, two_turns))
      assert_includes output, '2 responses'
      assert_metric output, 'Input', 300
    end
  end
end

class AntigravityUnreadableUsageTest < Minitest::Test
  include AntigravityUsageFixture
  include MetricAssert

  def test_a_transcript_outside_the_conversation_layout_is_unidentifiable
    Dir.mktmpdir do |home|
      copy = File.join(home, 'saved.jsonl')
      FileUtils.cp(write_transcript(home, two_turns), copy)
      assert_unavailable(explicit(copy, '--all-turns'))
    end
  end

  def test_a_missing_transcript_reports_no_responses
    Dir.mktmpdir do |home|
      assert_unavailable(report('--host', 'antigravity', environment: session(home)))
      assert_unavailable(explicit(File.join(home, 'brain', CONVERSATION, '.system_generated', 'logs', 'gone.jsonl')))
    end
  end

  def test_a_named_pipe_in_the_conversation_layout_is_not_opened
    skip 'needs named pipes' unless File.respond_to?(:mkfifo)
    Dir.mktmpdir do |home|
      pipe = File.join(File.dirname(write_transcript(home, two_turns)), 'pipe.jsonl')
      File.mkfifo(pipe)
      writer = Thread.new { release_reader(pipe) }
      assert_unavailable(explicit(pipe, '--all-turns'))
    ensure
      writer&.kill
    end
  end

  def test_a_relative_data_directory_is_not_searched
    Dir.mktmpdir do |home|
      write_transcript(home, two_turns)
      environment = session(home).merge('ANTIGRAVITY_APP_DATA_DIR' => File.basename(home))
      output, _error, _status = Open3.capture3(CLEAR.merge(environment), *COMMAND, 'usage', '--commit', COMMIT,
                                               '--contribution', 'implementation', chdir: File.dirname(home))
      assert_unavailable(output)
    end
  end

  def test_an_unreadable_line_hides_a_turn_boundary_so_nothing_is_counted
    Dir.mktmpdir do |home|
      unreadable_lines.each do |line|
        file = write_transcript(home, [prompt(0, '10'), response(1, '11', 900), line, response(3, '21', 100)])
        assert_unavailable(explicit(file))
        assert_unavailable(explicit(file, '--turn', '0'))
      end
    end
  end

  def test_a_counter_that_is_not_a_whole_number_is_unknown_and_never_zero
    Dir.mktmpdir do |home|
      output = explicit(write_transcript(home, [prompt(0, '10'), response(1, '11', 300), response(2, '12', '999')]))
      assert_includes output, '2 responses'
      assert_metric output, 'Input', 'UNKNOWN'
      assert_metric output, 'Output', 40
      refute_match(/999|SENSITIVE/, without_usage_identity(output))
    end
  end

  def test_a_response_before_any_user_input_has_no_turn
    Dir.mktmpdir do |home|
      output = explicit(write_transcript(home, [response(0, '10', 999), prompt(1, '11'), response(2, '12', 300)]),
                        '--all-turns')
      assert_includes output, '1 responses'
      assert_includes output, 'Unreadable or unidentifiable records'
      assert_metric output, 'Input', 300
    end
  end

  private

  # A user step that is not JSON, then steps without a whole-number index or a readable type.
  def unreadable_lines
    steps = [response('x', '13', 999), response(4, '14', 999).merge(type: nil),
             response(5, '15', 999).merge(type: ' ')]
    [JSON.generate(prompt(2, '20')).sub('"USER_INPUT"', 'USER_INPUT'), *steps.map { |step| JSON.generate(step) }]
  end

  def assert_unavailable(output)
    assert_includes output, 'Responses: UNKNOWN'
    assert_includes output, 'Unreadable or unidentifiable records'
    refute_match(/900|999|SENSITIVE/, without_usage_identity(output))
  end
end

class AntigravityPrintUsageTest < Minitest::Test
  include AntigravityUsageFixture
  include MetricAssert

  def test_print_json_independent_call_is_priced_with_google_rates
    Dir.mktmpdir do |dir|
      file = write_print_json(dir, 'ok.json', print_payload)
      assert_priced_print(review_usage(file))
      default_report = explicit(file)
      assert_priced_print(default_report)
      assert_includes default_report, 'Scope: independent Antigravity CLI call.'
      refute_includes default_report, 'including its subagents'
      assert_priced_print(explicit(file, '--turn', CONVERSATION))
    end
  end

  def test_print_json_unmatched_turn_names_conversation_id
    Dir.mktmpdir do |dir|
      file = write_print_json(dir, 'ok.json', print_payload)
      _output, error, status = capture_report('--host', 'antigravity', '--file', file, '--turn', '7')
      refute_predicate status, :success?
      assert_includes error, 'conversation_id for agy print JSON'
    end
  end

  def test_pretty_print_json_keeps_max_effort
    Dir.mktmpdir do |dir|
      pretty = File.join(dir, 'pretty.json')
      File.write(pretty, JSON.pretty_generate(print_payload.merge(model: 'gemini-4-argon', effort: 'max')))
      assert_metric review_usage(pretty), 'Effort', 'max'
    end
  end

  def test_unmarked_raw_print_json_is_refused_without_misreporting_scope
    Dir.mktmpdir do |dir|
      raw = write_print_json(dir, 'raw.json', print_payload.except(:shaka_usage_scope))
      default_report = explicit(raw)
      assert_includes default_report, 'Scope: unavailable Antigravity source.'
      refute_includes default_report, 'including its subagents'
      [default_report, explicit(raw, '--all-turns')].each do |output|
        assert_includes output, 'Responses: UNKNOWN'
        assert_includes output, 'Unreadable or unidentifiable records'
      end
    end
  end

  def test_print_json_error_or_missing_conversation_id_is_unreadable
    Dir.mktmpdir do |dir|
      [{ status: 'ERROR', error: 'boom' }, { conversation_id: '' }].each_with_index do |override, index|
        file = write_print_json(dir, "bad-#{index}.json", print_payload.merge(override))
        assert_includes explicit(file), 'Scope: unavailable Antigravity source.'
        output = explicit(file, '--all-turns')
        assert_includes output, 'Responses: UNKNOWN'
        assert_includes output, 'Unreadable or unidentifiable records'
      end
    end
  end

  private

  def print_payload
    { conversation_id: CONVERSATION, status: 'SUCCESS', shaka_usage_scope: 'independent_call',
      model: 'gemini-4-argon-high', timestamp: '2026-11-22T16:57:21Z',
      usage: { input_tokens: 300, cache_read_tokens: 80, output_tokens: 40, thinking_tokens: 10, total_tokens: 340 } }
  end

  def write_print_json(dir, name, payload)
    file = File.join(dir, name)
    File.write(file, JSON.generate(payload))
    file
  end

  def review_usage(file)
    output, error, status = Open3.capture3(CLEAR, *COMMAND, 'usage', '--host', 'antigravity', '--file', file,
                                           '--commit', COMMIT, '--contribution', 'review', '--all-turns')
    assert_predicate status, :success?, error
    output
  end

  def assert_priced_print(output)
    assert_metric output, 'Provider', 'google'
    assert_metric output, 'Configured model', 'gemini-4-argon-high'
    assert_metric output, 'Effort', 'high'
    assert_metric output, 'Reasoning output', 10
    assert_metric output, 'Native total', 'UNKNOWN'
    assert_metric output, 'USD estimate', '$0.001008'
  end
end

class AntigravitySubagentUsageTest < Minitest::Test
  include AntigravityUsageFixture
  include MetricAssert

  def test_includes_child_subagent_without_user_input_and_redacts_prose
    Dir.mktmpdir do |home|
      write_single_turn_with_child(home)
      output = report(environment: session(home))
      assert_single_turn_child(output)
      refute_match(REDACTED_OUTPUT, without_usage_identity(output))
    end
  end

  def test_multi_turn_scoping_includes_only_subagents_from_selected_turns
    Dir.mktmpdir do |home|
      file = write_multi_turn_children(home)
      assert_scoped_turn(explicit(file), 'gemini-4-argon-high', 'gemini-4-argon-max', 300, 250)
      assert_scoped_turn(explicit(file, '--turn', '0'), 'gemini-4-argon-low', 'gemini-4-argon-medium', 900, 700)
      all_turns = explicit(file, '--all-turns')
      assert_includes all_turns, '4 responses'
      assert_metric all_turns, 'Input', 900, 300, 700, 250
    end
  end

  def test_unselected_turn_with_missing_subagent_does_not_taint_selected_turn
    Dir.mktmpdir do |home|
      file = write_transcript(home, multi_turn_with_subagents)
      write_transcript(home, child_transcript('23', 200), conversation: SUBAGENT_TWO)
      latest = explicit(file)
      assert_includes latest, '2 responses'
      assert_metric latest, 'Input', 500
      refute_includes latest, 'Gaps:'
    end
  end

  def test_since_time_scopes_parent_and_child_responses_by_timestamp
    Dir.mktmpdir do |home|
      file = write_since_time_children(home)
      output = explicit(file, '--since-time', '2026-11-22T16:57:21.500Z')
      assert_includes output, '3 responses'
      assert_metric output, 'Input', 700
    end
  end

  def test_since_time_refuses_when_a_subagent_transcript_is_missing
    Dir.mktmpdir do |home|
      file = write_transcript(home, single_spawn)
      _output, error, status = capture_report('--host', 'antigravity', '--file', file,
                                              '--since-time', '2026-11-22T16:57:10Z')
      refute_predicate status, :success?
      assert_includes error, '--since-time cannot scope incomplete native sources'
    end
  end

  def test_creation_object_with_braces_in_quoted_metadata_loads_child
    Dir.mktmpdir do |home|
      payload = JSON.pretty_generate(conversationId: SUBAGENT_ONE, workspaceUris: ['file:///tmp/café{1}/app'])
      created = step(2, 'GENERIC', '12', content: "Created the following subagent:\n#{payload}\nDone.")
      write_transcript(home, child_transcript('13', 400), conversation: SUBAGENT_ONE)
      output = explicit(write_transcript(home, [prompt(0, '10'), response(1, '11', 300, tool_calls: [subagent_call]),
                                                created]))
      assert_includes output, '2 responses'
      assert_metric output, 'Input', 700
      refute_includes output, 'Gaps:'
    end
  end

  private

  def write_single_turn_with_child(home)
    parent = [prompt(0, '10'),
              response(1, '11', 300, thinking: 'SENSITIVE-THINKING', tool_calls: [subagent_call(role: 'browser')]),
              subagent_created(2, '12', SUBAGENT_ONE), response(3, '15', 100)]
    child = [*child_transcript('13', 500, model: 'gemini-4-argon-low', thinking: 'SENSITIVE-CHILD-THINKING'),
             tool_output(2, '14')]
    write_transcript(home, parent)
    write_transcript(home, child, conversation: SUBAGENT_ONE)
  end

  def assert_single_turn_child(output)
    assert_includes output, '3 responses'
    assert_includes output, 'latest user turn of the conversation, including its subagents'
    refute_includes output, 'Subagent conversations excluded'
    assert_metric output, 'Configured model', 'gemini-4-argon-high', 'gemini-4-argon-low'
    assert_metric output, 'Input', 400, 500
    assert_metric output, 'Output', 40, 20
    assert_metric output, 'USD estimate', '$0.001208', '$0.001204'
  end

  def write_multi_turn_children(home)
    file = write_transcript(home, multi_turn_with_subagents)
    write_transcript(home, child_transcript('13', 700, model: 'gemini-4-argon-medium'), conversation: SUBAGENT_ONE)
    write_transcript(home, child_transcript('23', 250, model: 'gemini-4-argon-max'), conversation: SUBAGENT_TWO)
    file
  end

  def assert_scoped_turn(output, parent_model, child_model, parent_input, child_input)
    assert_includes output, '2 responses'
    assert_metric output, 'Configured model', parent_model, child_model
    assert_metric output, 'Input', parent_input, child_input
  end

  def write_since_time_children(home)
    file = write_transcript(home, multi_turn_with_subagents)
    write_transcript(home, [system_message(0, '12'), response(1, '13', 700), response(2, '25', 150)],
                     conversation: SUBAGENT_ONE)
    write_transcript(home, child_transcript('23', 250), conversation: SUBAGENT_TWO)
    file
  end
end

class AntigravitySubagentGraphTest < Minitest::Test
  include AntigravityUsageFixture
  include MetricAssert

  def test_nested_and_cyclic_subagents_are_counted_once_without_looping
    Dir.mktmpdir do |home|
      output = explicit(write_nested_cycle(home))
      assert_includes output, '3 responses'
      assert_metric output, 'Input', 1200
      assert_includes output, 'Gaps: Unreadable or missing subagent transcript.'
      refute_match(REDACTED_OUTPUT, without_usage_identity(output))
    end
  end

  def test_repeated_non_cyclic_subagent_reference_counts_once_without_a_gap
    Dir.mktmpdir do |home|
      parent = [prompt(0, '10'), response(1, '11', 300, tool_calls: [subagent_call, subagent_call]),
                subagent_created(2, '12', SUBAGENT_ONE), subagent_created(3, '12', SUBAGENT_ONE)]
      write_transcript(home, child_transcript('13', 400), conversation: SUBAGENT_ONE)
      output = explicit(write_transcript(home, parent))
      assert_includes output, '2 responses'
      assert_metric output, 'Input', 700
      refute_includes output, 'Gaps:'
    end
  end

  def test_sibling_branch_cycle_counts_each_child_once_and_reports_a_gap
    Dir.mktmpdir do |home|
      file = write_sibling_cycle(home)
      output = explicit(file)
      assert_includes output, '3 responses'
      assert_metric output, 'Input', 1200
      assert_includes output, 'Gaps: Unreadable or missing subagent transcript.'
      assert_since_time_refused(file)
    end
  end

  def test_deep_acyclic_subagent_chain_traverses_iteratively_without_stack_overflow
    Dir.mktmpdir do |home|
      output = explicit(write_chain(home, 20))
      assert_includes output, '21 responses'
      assert_metric output, 'Input', 2100
      refute_includes output, 'Gaps:'
    end
  end

  private

  def write_chain(home, depth)
    ids = (1..depth).map { |i| format('00000000-0000-4000-8000-%012x', i + 100) }
    ids.each_with_index { |id, idx| write_transcript(home, chain_steps(ids[idx + 1]), conversation: id) }
    write_transcript(home, [prompt(0, '10'), response(1, '11', 100, tool_calls: [subagent_call]),
                            subagent_created(2, '12', ids.first)])
  end

  def chain_steps(next_id)
    return child_transcript('12', 100) unless next_id

    [*child_transcript('12', 100, tool_calls: [subagent_call]), subagent_created(2, '12', next_id)]
  end

  def write_nested_cycle(home)
    write_transcript(home, [*child_transcript('13', 400, tool_calls: [subagent_call]),
                            subagent_created(2, '14', GRANDCHILD)], conversation: SUBAGENT_ONE)
    write_transcript(home, [*child_transcript('15', 500, tool_calls: [subagent_call]),
                            subagent_created(2, '16', CONVERSATION)], conversation: GRANDCHILD)
    write_transcript(home, [prompt(0, '10'), response(1, '11', 300, tool_calls: [subagent_call, subagent_call]),
                            subagent_created(2, '12', SUBAGENT_ONE), subagent_created(3, '12', SUBAGENT_ONE)])
  end

  def write_sibling_cycle(home)
    write_transcript(home, [*child_transcript('13', 400, tool_calls: [subagent_call]),
                            subagent_created(2, '14', SUBAGENT_TWO)], conversation: SUBAGENT_ONE)
    write_transcript(home, [*child_transcript('15', 500, tool_calls: [subagent_call]),
                            subagent_created(2, '16', SUBAGENT_ONE)], conversation: SUBAGENT_TWO)
    write_transcript(home, [prompt(0, '10'), response(1, '11', 300, tool_calls: [subagent_call, subagent_call]),
                            subagent_created(2, '12', SUBAGENT_ONE), subagent_created(3, '12', SUBAGENT_TWO)])
  end
end

class AntigravitySubagentSafetyTest < Minitest::Test
  include AntigravityUsageFixture
  include MetricAssert

  def test_non_subagent_tool_output_with_conversation_id_is_ignored
    Dir.mktmpdir do |home|
      parent = [prompt(0, '10'), response(1, '11', 300, tool_calls: [{ name: 'run_command', args: {} }]),
                subagent_created(2, '12', SUBAGENT_ONE)]
      write_transcript(home, child_transcript('13', 999), conversation: SUBAGENT_ONE)
      output = explicit(write_transcript(home, parent))
      assert_includes output, '1 responses'
      assert_metric output, 'Input', 300
      refute_includes output, 'Gaps:'
    end
  end

  def test_missing_corrupt_and_directory_child_transcripts_report_explicit_gaps
    Dir.mktmpdir do |home|
      file = write_transcript(home, single_spawn)
      assert_subagent_gap(explicit(file))
      child_file = write_transcript(home, [system_message(0, '12'), '{not-json'], conversation: SUBAGENT_ONE)
      assert_subagent_gap(explicit(file))
      FileUtils.rm_f(child_file)
      FileUtils.mkdir_p(child_file)
      assert_subagent_gap(explicit(file))
    end
  end

  def test_named_pipe_child_transcript_is_not_opened
    skip 'needs named pipes' unless File.respond_to?(:mkfifo)
    Dir.mktmpdir do |home|
      file = write_transcript(home, single_spawn)
      pipe = child_path(home, SUBAGENT_ONE)
      File.mkfifo(pipe)
      writer = Thread.new { release_reader(pipe) }
      assert_subagent_gap(explicit(file))
    ensure
      writer&.kill
    end
  end

  def test_malformed_subagent_reference_reports_a_gap
    Dir.mktmpdir do |home|
      assert_subagent_gap(explicit(write_transcript(home, single_spawn('../escape'))))
    end
  end

  def test_unreadable_child_transcript_reports_a_gap_without_losing_parent_usage
    skip 'root can read mode 000 files' if Process.uid.zero?
    Dir.mktmpdir do |home|
      file = write_transcript(home, single_spawn)
      child_file = write_transcript(home, child_transcript('13', 500), conversation: SUBAGENT_ONE)
      File.chmod(0o000, child_file)
      assert_subagent_gap(explicit(file))
    ensure
      File.chmod(0o600, child_file) if child_file && File.exist?(child_file)
    end
  end

  def test_failed_invoke_subagent_call_adds_no_gap_and_retains_no_prose
    Dir.mktmpdir do |home|
      file = write_transcript(home, failed_subagent_parent)
      steps, skipped = Shaka::AntigravityTranscript.steps(file)
      assert_equal 0, skipped
      refute_match(/SENSITIVE/, steps.to_s)
      output = explicit(file, '--since-time', '2026-11-22T16:57:10Z')
      assert_metric output, 'Input', 300
      refute_includes output, 'Gaps:'
    end
  end

  private

  def failed_subagent_parent
    [prompt(0, '10'), response(1, '11', 300, thinking: 'SENSITIVE-THINKING', tool_calls: [subagent_call]),
     step(2, 'GENERIC', '12', content: 'SENSITIVE-ERROR: unknown subagent type')]
  end
end

class AntigravitySubagentBoundaryTest < Minitest::Test
  include AntigravityUsageFixture
  include MetricAssert

  def test_sibling_bare_json_does_not_consume_pending_subagent_invocation
    Dir.mktmpdir do |home|
      write_transcript(home, child_transcript('13', 400), conversation: SUBAGENT_ONE)
      write_transcript(home, child_transcript('13', 999), conversation: SUBAGENT_TWO)
      output = explicit(write_transcript(home, sibling_bare_json_parent))
      assert_includes output, '2 responses'
      assert_metric output, 'Input', 700
    end
  end

  def test_empty_child_transcript_reports_a_gap_and_blocks_since_time
    Dir.mktmpdir do |home|
      file = write_transcript(home, single_spawn)
      File.write(child_path(home, SUBAGENT_ONE), '')
      assert_subagent_gap(explicit(file))
      assert_since_time_refused(file)
    end
  end

  def test_symlinked_child_file_outside_brain_is_refused
    Dir.mktmpdir do |home|
      outside = write_outside_transcript(home, 'outside.jsonl')
      file = write_transcript(home, single_spawn)
      File.symlink(outside, child_path(home, SUBAGENT_ONE))
      assert_subagent_gap(explicit(file))
    end
  end

  def test_symlinked_child_directory_outside_brain_is_refused
    Dir.mktmpdir do |home|
      outside_dir = File.join(home, 'outside_conv')
      write_outside_transcript(outside_dir, '.system_generated/logs/transcript.jsonl')
      file = write_transcript(home, single_spawn)
      File.symlink(outside_dir, File.join(home, 'brain', SUBAGENT_ONE))
      assert_subagent_gap(explicit(file))
    end
  end

  def test_malformed_creation_object_ignores_valid_id_in_trailing_prose
    Dir.mktmpdir do |home|
      malformed = subagent_created(2, '12', '../escape')
      malformed[:content] = "#{malformed[:content]}\n\"conversationId\": \"#{SUBAGENT_ONE}\""
      write_transcript(home, child_transcript('13', 999), conversation: SUBAGENT_ONE)
      file = write_transcript(home, [prompt(0, '10'), response(1, '11', 300, tool_calls: [subagent_call]), malformed])
      assert_subagent_gap(explicit(file))
    end
  end

  def test_sibling_command_output_with_marker_does_not_consume_pending_spawn
    Dir.mktmpdir do |home|
      write_transcript(home, child_transcript('13', 400), conversation: SUBAGENT_ONE)
      write_transcript(home, child_transcript('13', 999), conversation: SUBAGENT_TWO)
      output = explicit(write_transcript(home, sibling_marker_parent))
      assert_includes output, '2 responses'
      assert_metric output, 'Input', 700
    end
  end

  def test_truncated_creation_header_without_brace_reports_a_gap_and_blocks_since_time
    Dir.mktmpdir do |home|
      truncated = step(2, 'GENERIC', '12', content: "Created At: 2026-11-22T16:57:12Z\nCreated the following subagent:")
      file = write_transcript(home, [prompt(0, '10'), response(1, '11', 300, tool_calls: [subagent_call]), truncated])
      assert_subagent_gap(explicit(file))
      assert_since_time_refused(file)
    end
  end

  def test_unterminated_string_in_creation_json_terminates_with_a_gap
    Dir.mktmpdir do |home|
      corrupt = step(2, 'GENERIC', '12', content: "Created the following subagent:\n{\"conversationId\": \"abc")
      file = write_transcript(home, [prompt(0, '10'), response(1, '11', 300, tool_calls: [subagent_call]), corrupt])
      assert_subagent_gap(explicit(file))
      assert_since_time_refused(file)
    end
  end

  def test_symlinked_parent_transcript_refuses_cross_brain_child_lookup
    Dir.mktmpdir do |root|
      brain_a = File.join(root, 'a')
      brain_b = File.join(root, 'b')
      real_parent = write_transcript(brain_b, single_spawn)
      write_transcript(brain_a, child_transcript('13', 888), conversation: SUBAGENT_ONE)
      write_transcript(brain_b, child_transcript('13', 999), conversation: SUBAGENT_ONE)
      linked_parent = child_path(brain_a, CONVERSATION)
      File.symlink(real_parent, linked_parent)
      assert_subagent_gap(explicit(linked_parent))
    end
  end

  private

  def sibling_marker_parent
    [prompt(0, '10'), response(1, '11', 300, tool_calls: [{ name: 'run_command', args: {} }, subagent_call]),
     subagent_created(2, '12', SUBAGENT_TWO), subagent_created(3, '12', SUBAGENT_ONE)]
  end

  def sibling_bare_json_parent
    [prompt(0, '10'), response(1, '11', 300, tool_calls: [{ name: 'run_command', args: {} }, subagent_call]),
     step(2, 'GENERIC', '12', content: JSON.generate(conversationId: SUBAGENT_TWO)),
     subagent_created(3, '12', SUBAGENT_ONE)]
  end

  def write_outside_transcript(root, relative)
    path = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#{JSON.generate(response(1, '13', 999))}\n")
    path
  end
end
