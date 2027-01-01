# frozen_string_literal: true

require_relative 'usage_journal_test'
require_relative 'claude_usage_fixture'
require 'shaka/usage/journal_command'
require 'securerandom'

module CouncilUsageFixture
  include ClaudeUsageFixture
  include UsageJournalFixture

  DRIVERS = { 'codex' => 'codex', 'claude-code' => 'claudeAgent', 'antigravity' => 'antigravity' }.freeze

  def setup
    @directory = Dir.mktmpdir
    @database = File.join(@directory, 'userdata/statev2.sqlite')
    FileUtils.mkdir_p(File.dirname(@database))
    @github = UsageJournalTest::GitHub.new
    @journal = reader(@github)
    @env = %w[T3CODE_HOME CODEX_HOME CLAUDE_CONFIG_DIR ANTIGRAVITY_APP_DATA_DIR].to_h { |key| [key, @directory] }
    @env['T3CODE_THREAD_ID'] = 'parent'
    @file = File.join(@directory, 'private.json')
    @delegates = []
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def publish
    File.write(@file, JSON.generate(@delegates))
    options = Shaka::UsageJournalCommand.parse(['--council', @file])
    Shaka::CouncilUsage.new(options.fetch(:council), environment: @env).publish(@journal)
  end

  def sql(statement)
    _, error, status = Open3.capture3('sqlite3', @database, stdin_data: statement)
    assert_predicate status, :success?, error
  rescue Errno::ENOENT
    skip 'sqlite3 unavailable'
  end

  def create_tables
    sql(<<~SQL)
      CREATE TABLE orchestration_v2_projection_run_attempts(thread_id,run_id,attempt_id,provider_thread_id,provider,status);
      CREATE TABLE orchestration_v2_projection_provider_threads(thread_id,provider_thread_id,driver,payload_json);
      CREATE TABLE orchestration_v2_projection_provider_turns(thread_id,provider_thread_id,run_attempt_id,status);
    SQL
  end

  def add_delegate(host, round)
    num = @delegates.size + 1
    @native = SecureRandom.uuid
    @delegates << { host:, round:, commit: round == 1 ? COMMIT : 'b' * 40, thread: "private-#{num}", run: "r#{num}" }
    add_metadata(DRIVERS.fetch(host), num)
    write_session(host, num)
  end

  def add_metadata(driver, num)
    payload = JSON.generate(nativeThreadRef: { strength: 'strong', driver:, nativeId: @native })
    sql(<<~SQL)
      INSERT INTO orchestration_v2_projection_run_attempts
        VALUES ('private-#{num}','r#{num}','a#{num}','p#{num}','#{driver}','completed');
      INSERT INTO orchestration_v2_projection_provider_threads
        VALUES ('private-#{num}','p#{num}','#{driver}','#{payload}'), ('private-#{num}','copy#{num}','#{driver}','#{payload}');
      INSERT INTO orchestration_v2_projection_provider_turns VALUES ('private-#{num}','p#{num}','a#{num}','completed');
    SQL
  end

  def write_session(host, number)
    case host
    when 'codex' then write_codex(number)
    when 'claude-code'
      records = [prompt('turn'), priced_reply("reply#{number}", 10_000)]
      transcript(@directory, "#{@native}.jsonl", records.map { |item| item.merge(sessionId: @native) })
    when 'antigravity' then write_antigravity
    end
  end

  def write_codex(number)
    tokens = { input_tokens: 10_000, cached_input_tokens: 0, output_tokens: 20,
               cache_write_input_tokens: 0, reasoning_output_tokens: 0 }
    sample = { type: 'token_usage_record', payload: { turn_id: 't', response_id: "response#{number}", usage: tokens } }
    write("sessions/2026/12/10/rollout-#{@native}.jsonl",
          [{ type: 'session_meta', payload: { id: @native, model_provider: 'openai' } },
           { type: 'event_msg', payload: { type: 'task_started', turn_id: 't' } },
           { type: 'turn_context', payload: { turn_id: 't', model: 'gpt-6.2-sol', effort: 'high' } },
           sample, sample, sample.merge(payload: sample[:payload].merge(response_id: "next#{number}"))])
  end

  def write_antigravity
    write("brain/#{@native}/.system_generated/logs/transcript.jsonl",
          [{ step_index: 0, type: 'USER_INPUT', content: 'SENSITIVE' },
           { step_index: 1, type: 'PLANNER_RESPONSE', model: 'gemini-4-argon-high', input_tokens: 10_000,
             created_at: '2026-11-22T16:57:11Z', cache_read_tokens: 0, output_tokens: 20 }])
  end

  def token_only(usage)
    row = usage['records'].first
    column = row['columns'].first.merge('label' => 'review', 'usd' => 'UNKNOWN')
    row.merge('responses' => ['other'], 'columns' => [column])
  end

  def unpriced_file
    rows = [prompt('turn'), reply('reply1', 10_000)]
    transcript(@directory, "#{@native}.jsonl", rows.map { |row| row.merge(sessionId: @native) })
  end

  def ordinary_review(commit)
    Shaka::Usage.new(host: 'claude-code', files: [unpriced_file], all_turns: true, turns: [],
                     commit:, contribution: 'review').response_records
  end

  def write(path, records)
    file = File.join(@directory, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, records.map(&:to_json).join("\n"))
  end
end

class CouncilUsageTest < Minitest::Test
  include CouncilUsageFixture

  def test_two_rounds_share_a_directory_and_survive_republication
    two_rounds
    @journal.publish([record('other')], event: 'commit')
    first = publish
    assert_equal '$0.22 estimated (complete for listed delegates)', first['summary']
    assert_equal first['summary'], publish['summary']
    assert_equal 2, @github.writes.size
    assert_totals
  end

  def test_ambiguous_and_missing_runs_leave_a_named_gap
    create_tables
    add_delegate('codex', 1)
    add_delegate('claude-code', 1)
    sql("INSERT INTO orchestration_v2_projection_provider_turns VALUES ('private-2', 'other', 'other', 'completed')")
    @delegates << { host: 'antigravity', round: 1, commit: COMMIT }
    assert_match(/\$0.04.*partial.*claude-code.*antigravity/, publish['summary'])
    assert_equal(%w[codex codex], @journal.collect['records'].map { |row| row['host'] })
  end

  def test_unavailable_host_never_falls_back_to_the_calling_session
    @delegates << { host: 'codex', round: 1, commit: COMMIT, thread: 'private-1', run: 'r1' }
    assert_match(/UNKNOWN.*codex/, publish['summary'])
    assert_empty @github.writes
    refute_path_exists @database
  end

  def test_weak_reference_and_mismatched_run_are_not_evidence
    create_tables
    add_delegate('claude-code', 1)
    add_delegate('codex', 1)
    @delegates.last[:run] = "r2' OR 1=1 --"
    sql("UPDATE orchestration_v2_projection_provider_threads SET payload_json=replace(payload_json,'strong','weak')
         WHERE thread_id='private-1'")
    assert_match(/UNKNOWN.*claude-code.*codex/, publish['summary'])
    assert_empty @github.writes
  end

  def test_unsupported_host_or_schema_yields_no_cost
    create_tables
    add_delegate('codex', 1)
    @env.delete('T3CODE_THREAD_ID')
    assert_match(/UNKNOWN.*codex/, publish['summary'])
    @env['T3CODE_THREAD_ID'] = 'parent'
    sql('DROP TABLE orchestration_v2_projection_provider_turns')
    assert_match(/UNKNOWN.*codex/, publish['summary'])
    assert_empty @github.writes
  end

  def test_a_second_native_turn_disqualifies_a_single_t3_turn
    create_tables
    add_delegate('claude-code', 1)
    records = [prompt('first'), priced_reply('one', 100), prompt('second'), priced_reply('two', 100)]
    transcript(@directory, "#{@native}.jsonl", records.map { |row| row.merge(sessionId: @native) })
    assert_match(/UNKNOWN.*claude-code/, publish['summary'])
    assert_empty @github.writes
  end

  def test_one_native_session_cannot_cover_different_rounds
    create_tables
    add_delegate('codex', 1)
    @delegates << @delegates.first.merge(round: 2)
    assert_match(/UNKNOWN.*codex R1.*codex R2/, publish['summary'])
    assert_empty @github.writes
  end

  def test_refresh_uses_the_journal_price_even_if_a_session_disappears
    two_rounds
    original = publish['summary']
    FileUtils.remove_entry(File.join(@directory, 'brain'))
    assert_match(/\$0.22.*partial.*antigravity/, publish['summary'])
    assert_includes original, '$0.22'
  end

  private

  def two_rounds
    create_tables
    [1, 2].each { |round| DRIVERS.each_key { |host| add_delegate(host, round) } }
    @delegates << @delegates.first
    @delegates << @delegates.first.merge(extra: 'ignored')
  end

  def assert_totals
    rows = @journal.collect['records']
    reviews = rows.select { |row| row['contribution'] == 'review' }
    assert_review_rows(reviews)
    body = Shaka::UsageDetails.new(@journal.collect).detail['body']
    assert_equal 6, body.scan(/^\| Council R/).size
    assert_includes body, '**Total** | $0.32'
    refute_match(/SENSITIVE|private-|Local adversarial|#{Regexp.escape(@directory)}|#{@native}/, JSON.generate(rows))
  end

  def assert_review_rows(reviews)
    assert_equal 8, reviews.flat_map { |row| row['responses'] }.uniq.size
    assert_equal [COMMIT, 'b' * 40], reviews.flat_map { |row| row['commits'] }.uniq
  end
end

class CouncilRefreshTest < Minitest::Test
  include CouncilUsageFixture

  def test_retry_cannot_reassign_a_published_response
    create_tables
    add_delegate('codex', 1)
    assert_includes publish['summary'], 'complete'
    @delegates.first.merge!(round: 2, commit: 'b' * 40)
    assert_match(/partial.*codex R2/, publish['summary'])
    assert_equal [COMMIT], @journal.collect.dig('records', 0, 'commits')
  end

  def test_claude_tool_result_in_one_prompt
    create_tables
    add_delegate('claude-code', 1)
    call = priced_reply('tool', 10_000)
    call[:message][:content] = [{ type: 'tool_use', id: 'tool1' }]
    result = prompt('turn', [{ type: 'tool_result', tool_use_id: 'tool1', content: 'SENSITIVE' }])
    records = [prompt('turn'), call, result, priced_reply('reply', 10_000)]
    transcript(@directory, "#{@native}.jsonl", records.map { |row| row.merge(sessionId: @native) })
    assert_includes publish['summary'], '$0.10 estimated (complete for listed delegates)'
  end

  def test_claude_sidecar_is_a_gap_without_reading_it
    create_tables
    add_delegate('claude-code', 1)
    transcript(@directory, "#{@native}/subagents/agent.jsonl", [prompt('turn'), priced_reply('nested', 100_000)])
    assert_match(/\$0.05.*partial.*claude-code/, publish['summary'])
    assert_recovered_minimum
    FileUtils.remove_entry(File.join(@directory, 'projects/repo', @native))
    retry_result = publish
    assert_match(/partial.*claude-code/, retry_result['summary'])
    assert_empty retry_result['comments']
  end

  def test_unanswered_second_turn_prevents_attribution
    add_antigravity_step(type: 'USER_INPUT')
    assert_match(/UNKNOWN.*antigravity/, publish['summary'])
    assert_empty @github.writes
  end

  def test_nested_work_cannot_be_claimed_as_complete
    add_antigravity_step(type: 'PLANNER_RESPONSE', tool_calls: [{ name: 'invoke_subagent' }],
                         model: 'gemini-4-argon-high', input_tokens: 100, cache_read_tokens: 10, output_tokens: 30,
                         created_at: '2026-11-22T16:57:12Z')
    file = File.join(@directory, "brain/#{@native}/.system_generated/logs/transcript.jsonl")
    rewrite = JSON.parse(File.readlines(file).last).except('tool_calls')
    File.write(file, "\n#{rewrite.to_json}", mode: 'a')
    add_delegate('codex', 1)
    assert_match(/partial.*antigravity/, publish['summary'])
  end

  def test_ordinary_coverage_survives_relabelling
    ordinary_snapshot
    publish
    assert @journal.covers?('b' * 40)
    refute @journal.covers?(COMMIT)
    assert_equal 1, @journal.response_records.size
  end

  def test_council_attribution_survives_an_earlier_regular_snapshot
    file = ordinary_snapshot
    publish
    assert_includes publish['summary'], 'complete'
    assert_includes @journal.response_records.first.dig('columns', 0, 'label'), COMMIT
    File.unlink(file)
    assert_match(/\$0.05.*partial/, publish['summary'])
    assert_equal 1, @journal.response_records.size
  end

  private

  def assert_recovered_minimum
    @journal.publish([record('implementation')], event: 'commit')
    detail = Shaka::UsageDetails.new(@journal.collect).detail
    assert_equal '$0.15+', detail['estimate']
    assert_includes detail['body'], 'nested work omitted'
  end

  def ordinary_snapshot
    create_tables
    add_delegate('claude-code', 1)
    file = Shaka::ClaudeUsage.session_file(@native, environment: @env)
    prior = Shaka::Usage.new(host: 'claude-code', files: [file], all_turns: true, turns: [],
                             commit: 'b' * 40, contribution: 'review')
    @journal.publish(prior.response_records, event: 'review')
    file
  end

  def add_antigravity_step(**fields)
    create_tables
    add_delegate('antigravity', 1)
    file = File.join(@directory, "brain/#{@native}/.system_generated/logs/transcript.jsonl")
    File.write(file, "\n#{JSON.generate(fields.merge(step_index: 2))}", mode: 'a')
  end
end

class CouncilCoverageTest < Minitest::Test
  include CouncilUsageFixture

  def test_codex_task_start_without_context_is_a_boundary
    create_tables
    add_delegate('codex', 1)
    file = Shaka::CodexUsage.session_file(@native, environment: @env)
    start = { type: 'event_msg', payload: { type: 'task_started', turn_id: 'second' } }
    File.write(file, "\n#{start.to_json}", mode: 'a')
    assert_match(/UNKNOWN.*codex/, publish['summary'])
    assert_empty @github.writes
  end

  def test_known_gap_marks_the_headline_and_total_as_minimums
    create_tables
    add_delegate('codex', 1)
    @delegates << { host: 'grok', round: 1, commit: COMMIT }
    assert_match(/partial.*grok/, publish['summary'])
    @journal.publish([record('other')], event: 'commit')
    detail = Shaka::UsageDetails.new(publish.fetch('usage')).detail
    assert_equal '$0.14+', detail['estimate']
    assert_includes detail['body'], '**Total** | $0.14+'
  end

  def test_full_retry_preserves_the_only_saved_attribution
    create_tables
    add_delegate('codex', 1)
    publish
    @delegates << @delegates.first.merge(round: 2)
    retry_result = publish
    assert_equal '$0.04 estimated (partial) — missing codex R2', retry_result['summary']
    assert_empty retry_result['comments']
  end

  def test_later_ordinary_snapshot_adds_handoff_evidence_without_another_charge
    create_tables
    add_delegate('codex', 1)
    publish
    records = ordinary_responses
    @journal.publish(records, event: 'handoff')
    assert @journal.covers?('c' * 40)
    refute @journal.covers?(COMMIT)
    assert_empty @journal.publish(records, event: 'handoff')
    assert_equal '$0.04 estimated (complete for listed delegates)', publish['summary']
  end

  def test_council_alone_does_not_cover_the_handoff
    create_tables
    add_delegate('codex', 1)
    publish
    refute @journal.covers?(COMMIT)
    refute @github.comments.first['body'].start_with?(Shaka::UsageJournal::MARK, Shaka::UsageJournal::V1_MARK)
    @journal.publish([record('other')], event: 'commit')
    assert @journal.covers?(COMMIT)
  end

  private

  def ordinary_responses
    file = Shaka::CodexUsage.session_file(@native, environment: @env)
    usage = Shaka::Usage.new(host: 'codex', files: [file], all_turns: true, turns: [],
                             commit: 'c' * 40, contribution: 'review')
    usage.response_records
  end
end

class CouncilOverlapTest < Minitest::Test
  include CouncilUsageFixture

  def test_no_current_rate_reuses_the_exact_ordinary_journal_price
    create_tables
    add_delegate('claude-code', 1)
    save_ordinary_price
    assert_includes publish['summary'], '$0.05 estimated (complete for listed delegates)'
    assert_empty publish['comments']
    assert @journal.covers?('b' * 40)
    refute @journal.covers?(COMMIT)
  end

  def test_missing_rate_cannot_replace_a_price_saved_only_in_the_description
    create_tables
    add_delegate('claude-code', 1)
    prior = Shaka::UsageDetails.new(publish['usage']).detail['body']
    @journal = reader(UsageJournalTest::GitHub.new)
    @journal.publish([record('first')], event: 'commit')
    refreshed = without_rate(prior)
    assert_includes refreshed['body'], '| **Total** | $0.15+'
    assert_equal '$0.15+', refreshed['estimate']
  end

  def test_unpriced_prior_review_keeps_the_new_price
    create_tables
    add_delegate('claude-code', 1)
    publish
    prior = description_with_extra_response('UNKNOWN')
    @journal.publish([record('first')], event: 'commit')
    content, = Shaka::UsageRecords.carry({ 'usage' => @journal.collect }, prior)
    detail = Shaka::UsageDetails.new(content['usage']).detail
    assert_includes detail['body'], '| **Total** | $0.15+'
    assert_equal '$0.15+', detail['estimate']
  end

  def test_token_only_record_cannot_complete_a_council_replacement_of_a_priced_bundle
    create_tables
    add_delegate('claude-code', 1)
    usage = publish['usage']
    prior = description_with_extra_response
    usage['records'].push(token_only(usage), record('implementation'))
    content, = Shaka::UsageRecords.carry({ 'usage' => usage }, prior)
    assert_equal '$0.20+', Shaka::UsageDetails.new(content['usage']).detail['estimate']
  end

  def test_overlap_preserves_the_prior_estimate_and_names_the_excluded_council_row
    prior = overlapping_review
    content, = Shaka::UsageRecords.carry({ 'usage' => @journal.collect }, prior)
    detail = Shaka::UsageDetails.new(content['usage']).detail
    assert_includes detail['body'], '| **Total** | $0.35+'
    assert_match(/Council R1 .*overlap.*excluded/, detail['body'])
    assert_includes detail['estimate'], '$0.35+'
  end

  def test_older_writers_can_sum_saved_columns_without_counting_overlap
    prior = overlapping_review
    [@journal.collect, { 'records' => [record('extra')], 'note' => '' }].each do |usage|
      content, = Shaka::UsageRecords.carry({ 'usage' => usage }, prior)
      body = Shaka::UsageDetails.new(content['usage']).detail['body']
      assert_equal 1, saved_council_prices(body)
      prior = [Shaka::Publishing::OPEN_MARK, body, Shaka::Publishing::CLOSE_MARK].join("\n")
    end
  end

  private

  def saved_council_prices(body)
    columns = body.scan(Shaka::UsageDetails::HIDDEN).flat_map { |json,| JSON.parse(json) }
    columns.count { |column| Shaka::UsageColumnCheck.council?(column) && Shaka::UsageRows.priced?(column['usd']) }
  end

  def save_ordinary_price
    row = ordinary_review('b' * 40).first
    row['columns'].first['usd'] = '$0.05'
    @journal.publish([row], event: 'review')
  end

  def without_rate(prior)
    unpriced_file
    body = [Shaka::Publishing::OPEN_MARK, prior, Shaka::Publishing::CLOSE_MARK].join("\n")
    content, = Shaka::UsageRecords.carry({ 'usage' => publish['usage'] }, body)
    Shaka::UsageDetails.new(content['usage']).detail
  end

  def overlapping_review
    create_tables
    add_delegate('claude-code', 1)
    publish
    prior = description_with_extra_response
    add_delegate('claude-code', 1)
    @journal.publish([record('first'), record('second')], event: 'commit')
    assert_includes publish['summary'], '$0.10 estimated'
    prior
  end

  def description_with_extra_response(price = '$0.10')
    usage = @journal.collect
    row = usage['records'].first
    row['responses'] << 'other'
    row['columns'].first.merge!('label' => 'Claude review', 'usd' => price)
    body = Shaka::UsageDetails.new(usage).detail['body']
    [Shaka::Publishing::OPEN_MARK, body, Shaka::Publishing::CLOSE_MARK].join("\n")
  end
end

class CouncilGapTest < Minitest::Test
  include CouncilUsageFixture

  def test_unpriced_ordinary_review_preserves_a_council_charge_saved_only_in_the_description
    create_tables
    add_delegate('claude-code', 1)
    prior = partial_report
    @journal = reader(UsageJournalTest::GitHub.new)
    @journal.publish([record('first')], event: 'commit')
    @journal.publish(ordinary_review(COMMIT), event: 'review')
    assert_equal '$0.15+', refreshed(prior, publish['usage'])
  end

  def test_contradictory_claude_session_ids_disqualify_a_single_turn
    create_tables
    add_delegate('claude-code', 1)
    messages = [prompt('turn').merge(sessionId: @native),
                priced_reply('reply1', 10_000).merge(sessionId: SecureRandom.uuid)]
    transcript(@directory, "#{@native}.jsonl", messages)
    assert_match(/UNKNOWN.*claude-code R1/, publish['summary'])
    assert_empty @github.writes
  end

  def test_contradictory_codex_session_ids_disqualify_a_single_turn
    create_tables
    add_delegate('codex', 1)
    file = Shaka::CodexUsage.session_file(@native, environment: @env)
    metadata = { type: 'session_meta', payload: { id: SecureRandom.uuid } }
    File.write(file, "\n#{metadata.to_json}", mode: 'a')
    assert_empty Shaka::CodexUsage.new([file], [], all_turns: true).gaps
    assert_match(/UNKNOWN.*codex R1/, publish['summary'])
    assert_empty @github.writes
  end

  def test_counterless_responses_do_not_conflict_across_rounds
    create_tables
    add_incomplete_round(1)
    assert_match(/0.02.*partial.*codex R1/, publish['summary'])
    add_incomplete_round(2)
    assert_match(/0.04.*partial.*codex R1.*codex R2/, publish['summary'])
    assert_empty publish['comments']
  end

  def test_quoting_a_gap_row_does_not_change_an_ordinary_estimate
    @journal.publish([record('other')], event: 'commit')
    assert_equal '$0.10', refreshed("~~~\n| Unmeasured Council work |\n~~~", @journal.collect)
  end

  def test_aggregate_only_source_leaves_other_delegates_available
    create_tables
    add_delegate('codex', 1)
    add_delegate('antigravity', 1)
    write("brain/#{@native}/.system_generated/logs/transcript.jsonl",
          [{ conversation_id: @native, status: 'SUCCESS', shaka_usage_scope: 'independent_call' }])
    assert_match(/0.04.*partial.*antigravity R1/, publish['summary'])
    assert_empty publish['comments']
  end

  def test_refresh_preserves_a_minimum_until_the_owner_clears_the_gap
    create_tables
    add_delegate('codex', 1)
    @journal.publish([record('other')], event: 'commit')
    @delegates << { host: 'grok', round: 1, commit: COMMIT }
    prior = partial_report
    assert_saved_gap(prior)
    assert_equal '$0.14+', refreshed(prior, @journal.collect)
    assert_shortened_retry(prior)
  end

  def test_recovery_before_the_first_description_cannot_prove_coverage
    create_tables
    add_delegate('codex', 1)
    @journal.publish([record('other')], event: 'commit')
    @delegates << { host: 'grok', round: 1, commit: COMMIT }
    publish
    recovered = Shaka::UsageDetails.new(reader(@github).collect).detail
    assert_equal '$0.14+', recovered['estimate']
    assert_includes recovered['body'], 'Unmeasured Council work'
  end

  private

  def partial_report = Shaka::UsageDetails.new(publish['usage']).detail['body']

  def assert_saved_gap(body)
    # A writer that only understands ordinary usage records must carry the minimum.
    records = Shaka::UsageRecords.text_records(body)
    gaps = records.reject { |record| record['complete'] || record['responses'].any? }
    assert_equal 1, gaps.size
    assert_empty gaps.first['commits']
    assert_empty gaps.first['sources']
  end

  def assert_shortened_retry(prior)
    @delegates.pop
    retry_usage = publish['usage']
    assert_equal '$0.14+', refreshed(prior, retry_usage)
    [nil, 'false'].each do |value|
      assert_equal '$0.14+', refreshed(prior, retry_usage.merge('council_partial' => value))
    end
    assert_equal '$0.14', refreshed(prior, retry_usage.merge('council_partial' => false))
  end

  def refreshed(prior, usage)
    body = [Shaka::Publishing::OPEN_MARK, prior, Shaka::Publishing::CLOSE_MARK].join("\n")
    content, = Shaka::UsageRecords.carry({ 'usage' => usage }, body)
    Shaka::UsageDetails.new(content['usage']).detail['estimate']
  end

  def add_incomplete_round(round)
    add_delegate('codex', round)
    file = Shaka::CodexUsage.session_file(@native, environment: @env)
    lines = File.readlines(file).map { |line| JSON.parse(line) }
    lines.last['payload']['usage'] = {}
    File.write(file, lines.map(&:to_json).join("\n"))
  end
end

class CouncilCopyTest < Minitest::Test
  include CouncilUsageFixture

  def test_a_saved_charge_cannot_cover_two_claims_with_the_same_round_and_commit
    create_tables
    add_delegate('claude-code', 1)
    publish
    add_delegate('claude-code', 1)
    copy_first_response
    result = publish
    assert_match(/0.05.*partial.*claude-code R1/, result['summary'])
    assert_empty result['comments']
    assert result['usage']['council_partial']
  end

  def test_disputed_response_has_no_first_writer_but_distinct_work_still_counts
    create_tables
    add_copies
    assert_match(/UNKNOWN.*R1.*R2/, publish['summary'])
    @delegates.reverse!
    assert_match(/UNKNOWN.*R2.*R1/, publish['summary'])
    assert_empty @github.writes
    copy_first_response(priced_reply('other', 10_000))
    assert_match(/0.05.*partial.*R2.*R1/, publish['summary'])
  end

  private

  def add_copies
    add_delegate('claude-code', 1)
    add_delegate('claude-code', 2)
    copy_first_response
  end

  def copy_first_response(*extra)
    records = [prompt('turn'), priced_reply('reply1', 10_000), *extra]
    transcript(@directory, "#{@native}.jsonl", records.map { |row| row.merge(sessionId: @native) })
  end
end

class CouncilAntigravityTest < Minitest::Test
  include CouncilUsageFixture

  def test_redirected_transcript_cannot_charge_another_conversation
    create_tables
    redirect(conversation(1), conversation(2))
    assert_match(/0.02.*partial.*antigravity R1/, publish['summary'])
    assert_equal ['b' * 40], @journal.response_records.first['commits']
    assert_empty publish['comments']
  end

  private

  def redirect(first, second)
    File.unlink(first)
    File.symlink(second, first)
  rescue NotImplementedError, Errno::EPERM, Errno::EACCES
    skip 'symlinks unavailable'
  end

  def conversation(round)
    add_delegate('antigravity', round)
    File.join(@directory, "brain/#{@native}/.system_generated/logs/transcript.jsonl")
  end
end
