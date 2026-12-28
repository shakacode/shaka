# frozen_string_literal: true

require_relative 'pi_usage_fixture'

class PiUsageTest < Minitest::Test
  include PiUsageFixture
  include PiUsageMutationFixture

  def test_detects_pi_and_uses_latest_active_branch_turn
    Dir.mktmpdir do |directory|
      output = discovered(write_session(directory, branched_session))
      assert_current_row(output)
      assert_pi_cost output, '$0.000300'
      assert_includes output, 'Pi recorded native nominal USD'
      assert_includes output, '2 responses'
      assert_includes output, 'Pi source versions: 3'
      assert_includes output, 'latest user turn on the active branch'
      refute_match(REDACTED_OUTPUT, without_usage_identity(output))
    end
  end

  def test_mixed_host_context_requires_an_explicit_host
    Dir.mktmpdir do |directory|
      file = write_session(directory, branched_session)
      environment = CLEAR.merge('PI_CODING_AGENT' => 'true', 'PI_SESSION_ID' => SESSION,
                                'PI_SESSION_FILE' => file, 'CODEX_THREAD_ID' => 'nested-codex')
      output, error, status = capture_report(environment: environment)
      refute_predicate status, :success?
      assert_empty output
      assert_includes error, 'invalid options'
      assert_current_row(report('--host', 'pi', environment: environment))
    end
  end

  def test_explicit_and_all_turns_never_include_abandoned_branches
    Dir.mktmpdir do |directory|
      file = write_session(directory, branched_session)
      explicit = report('--host', 'pi', '--file', file, '--turn', OLD_TURN, '--turn', CURRENT_TURN)
      all = report('--host', 'pi', '--file', file, '--all-turns')
      [explicit, all].each { |output| assert_active_rows(output) }
    end
  end

  def test_forked_sessions_deduplicate_response_ids_and_entry_fallbacks
    [false, true].each do |remove_response_ids|
      Dir.mktmpdir do |directory|
        output = fork_report(directory, remove_response_ids)
        assert_includes output, '3 responses'
        assert_metric output, 'Input', 900, 300
        assert_metric output, 'Native total', 967, 434
        assert_pi_cost output, '$0.000900', '$0.000300'
      end
    end
  end

  def test_missing_response_model_and_reasoning_remain_unknown
    Dir.mktmpdir do |directory|
      records = Marshal.load(Marshal.dump(branched_session))
      remove_optional_evidence(records)
      output = report('--host', 'pi', '--file', write_session(directory, records))
      assert_metric output, 'Routed model', 'UNKNOWN'
      assert_metric output, 'Input', 300
      assert_metric output, 'Reasoning output', 'UNKNOWN'
      assert_metric output, 'Native total', 434
    end
  end

  def test_zero_output_proves_zero_reasoning_when_counter_is_omitted
    Dir.mktmpdir do |directory|
      records = Marshal.load(Marshal.dump(branched_session))
      message = records.last[:message]
      message[:stopReason] = 'aborted'
      message[:usage].merge!(output: 0, totalTokens: 247)
      message[:usage].delete(:reasoning)
      output = report('--host', 'pi', '--file', write_session(directory, records))
      assert_metric output, 'Native total', 414
    end
  end

  def test_compaction_usage_is_disclosed_but_not_counted
    Dir.mktmpdir do |directory|
      records = branched_session << entry('compaction', 'dddddddd', 'cccccccc',
                                          summary: 'SENSITIVE-SUMMARY',
                                          usage: { input: 999, output: 99, cacheRead: 0, cacheWrite: 0,
                                                   totalTokens: 1098 })
      output = report('--host', 'pi', '--file', write_session(directory, records))
      assert_includes output, '2 responses'
      assert_includes output, 'Compaction/summary usage on active branch excluded'
      refute_match(/1098|SENSITIVE/, without_usage_identity(output))
    end
  end
end

class PiInvalidReasoningCostTest < Minitest::Test
  include PiUsageFixture

  def test_invalid_reasoning_on_openai_pi_does_not_restore_rate_cards
    Dir.mktmpdir do |directory|
      output = report('--host', 'pi', '--file', write_session(directory, openai_terra_invalid_reasoning))
      assert_pi_cost output, '$0.000100', 'UNKNOWN'
      refute_includes output, 'learn.chatgpt.com'
      refute_includes output, 'developers.openai.com'
    end
  end

  def test_missing_usage_on_openai_pi_does_not_restore_rate_cards
    Dir.mktmpdir do |directory|
      records = openai_terra_invalid_reasoning
      records.last[:message].delete(:usage)
      output = report('--host', 'pi', '--file', write_session(directory, records))
      assert_pi_cost output, '$0.000100', 'UNKNOWN'
      refute_includes output, 'learn.chatgpt.com'
      refute_includes output, 'developers.openai.com'
    end
  end

  private

  def openai_terra_invalid_reasoning
    records = Marshal.load(Marshal.dump(branched_session))
    message = records.last[:message]
    message[:provider] = 'openai'
    message[:model] = 'gpt-5.6-terra'
    message[:usage][:reasoning] = 21
    records
  end
end

class PiUsageFailuresTest < Minitest::Test
  include PiUsageFixture
  include PiUsageMutationFixture

  def test_ephemeral_pi_evidence_does_not_fall_back_to_codex
    assert_unknown_pi(report(environment: { 'PI_CODING_AGENT' => 'true' }))
  end

  def test_custom_session_identity_matches_exactly
    Dir.mktmpdir do |directory|
      records = branched_session
      records[0] = header('sdk.custom-session')
      output = discovered(write_session(directory, records), identity: 'sdk.custom-session')
      assert_current_row(output)
      assert_unknown_pi(discovered(write_session(directory, records), identity: 'other-session'))
    end
  end

  def test_only_v3_sessions_are_available
    Dir.mktmpdir do |directory|
      records = branched_session
      records[0] = header(SESSION, version: 2)
      assert_unavailable(write_session(directory, records))
    end
  end

  def test_missing_parent_makes_the_tree_unavailable
    Dir.mktmpdir do |directory|
      records = branched_session
      records.last[:parentId] = 'deadbeef'
      assert_unavailable(write_session(directory, records))
    end
  end

  def test_duplicate_entry_identity_makes_the_tree_unavailable
    Dir.mktmpdir do |directory|
      records = branched_session
      records << assistant('aaaaaaaa', CURRENT_TURN, 'SENSITIVE-CONFLICT', 999, CURRENT_ROUTE)
      assert_unavailable(write_session(directory, records))
    end
  end

  def test_malformed_json_makes_the_tree_unavailable
    Dir.mktmpdir do |directory|
      file = write_session(directory, branched_session, raw_tail: '{"SENSITIVE-INCOMPLETE"')
      assert_unavailable(file)
    end
  end

  def test_conflicting_response_copies_across_fork_headers_are_unknown
    Dir.mktmpdir do |directory|
      original, changed = forked_records(false)
      changed.last[:message][:usage].merge!(input: 999, totalTokens: 1066, cost: { total: 0.000999 })
      first = write_session(directory, original, name: 'first.jsonl')
      second = write_session(directory, changed, name: 'forked.jsonl')
      output = report('--host', 'pi', '--file', first, '--file', second)
      assert_includes output, 'Conflicting response copies'
      assert_metric output, 'Input', 100, 'UNKNOWN'
      assert_metric output, 'USD estimate', '$0.000100', 'UNKNOWN'
    end
  end

  def test_invalid_reasoning_makes_the_response_usage_unknown
    ['SENSITIVE', -1, 21].each do |reasoning|
      Dir.mktmpdir do |directory|
        records = Marshal.load(Marshal.dump(branched_session))
        records.last[:message][:usage][:reasoning] = reasoning
        output = report('--host', 'pi', '--file', write_session(directory, records))
        assert_metric output, 'Input', 'UNKNOWN'
        assert_includes output, 'Unreadable or unidentifiable records'
        refute_includes output, 'SENSITIVE'
      end
    end
  end

  def test_missing_or_invalid_native_cost_is_left_out_of_a_partial_estimate_without_losing_tokens
    [nil, 'SENSITIVE', -1].each do |cost|
      Dir.mktmpdir do |directory|
        records = Marshal.load(Marshal.dump(branched_session))
        set_native_cost(records, cost)
        output = report('--host', 'pi', '--file', write_session(directory, records))
        assert_partial_native_cost(output)
      end
    end
  end

  private

  def assert_partial_native_cost(output)
    assert_current_row(output)
    assert_metric output, 'USD estimate', '$0.000100 (partial)'
    assert_includes output, 'Pi recorded native nominal USD'
    assert_includes output, 'Partial estimate: 1 of 2 responses unpriced (Native nominal cost unavailable).'
    refute_includes output, 'SENSITIVE'
  end

  def assert_unknown_pi(output)
    assert_includes output, 'Pi source versions: UNKNOWN'
    assert_includes output, 'Responses: UNKNOWN'
    refute_includes output, 'Codex source versions'
    refute_includes output, '| 300 |'
  end
end
