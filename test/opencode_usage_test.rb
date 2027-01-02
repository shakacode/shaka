# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'open3'
require 'time'
require 'shaka/publication/usage_details'
require 'shaka/usage/journal'
require 'shaka/usage/usage'

module OpencodeUsageFixture
  COMMAND = SHAKA_COMMAND
  COMMIT = 'a' * 40
  SESSION = 'ses_0123456789abcdefABCDEF'
  CLEAR = { 'PI_CODING_AGENT' => nil, 'CODEX_THREAD_ID' => nil, 'CLAUDE_CODE_SESSION_ID' => nil,
            'CURSOR_CONVERSATION_ID' => nil, 'OPENCODE_SESSION_ID' => nil }.freeze
  OLD_USER = 'msg-old-user'
  NEW_USER = 'msg-new-user'
  ROW = <<~ROW.chomp
    | Metric | opencode |
    | --- | --- |
    | Provider | opencode |
    | Configured model | session-model |
    | Routed model | routed-model |
    | Effort | medium |
    | Input | 475 |
    | Cached input | 9201 |
    | Output | 314 |
    | Reasoning output | 5 |
    | Cache writes | 0 |
    | Native total | 9995 |
  ROW

  private

  def tokens(input, read, output, reasoning: 0, write: 0)
    { 'total' => input + read + output + reasoning + write, 'input' => input, 'output' => output,
      'reasoning' => reasoning, 'cache' => { 'read' => read, 'write' => write } }
  end

  def user_message(identity, created)
    { 'info' => { 'role' => 'user', 'id' => identity, 'time' => { 'created' => created } },
      'parts' => [{ 'type' => 'text', 'text' => 'SENSITIVE-TASK' }] }
  end

  def assistant_message(identity, parent, created, completed, message_tokens)
    { 'info' => { 'role' => 'assistant', 'id' => identity, 'parentID' => parent, 'agent' => 'build',
                  'modelID' => 'routed-model', 'providerID' => 'opencode', 'variant' => 'medium',
                  'tokens' => message_tokens, 'time' => { 'created' => created, 'completed' => completed } },
      'parts' => [{ 'type' => 'step', 'snapshot' => 'SENSITIVE-DIFF' }] }
  end

  def latest_fixture
    { 'info' => { 'version' => '1.18.31', 'model' => { 'id' => 'session-model' } },
      'messages' => [
        user_message(OLD_USER, 1_789_660_200_000),
        assistant_message('resp-old', OLD_USER, 1_789_660_200_001, 1_789_660_200_002, tokens(900, 0, 20)),
        user_message(NEW_USER, 1_789_660_287_052),
        assistant_message('resp-new', NEW_USER, 1_789_660_287_053, 1_789_660_292_357,
                          tokens(475, 9201, 314, reasoning: 5))
      ] }
  end

  def single_fixture(message, version: '1.18.31')
    { 'info' => { 'version' => version, 'model' => { 'id' => 'session-model' } },
      'messages' => [user_message(NEW_USER, 1_789_660_287_052), message] }
  end

  def write_export(directory, document, name: 'export.json')
    path = File.join(directory, name)
    File.write(path, JSON.generate(document))
    path
  end

  def report(*arguments, environment: {})
    args = [CLEAR.merge(environment), *COMMAND, 'usage', '--commit', COMMIT, '--contribution', 'implementation',
            *arguments]
    output, error, status = Open3.capture3(*args)
    assert_predicate status, :success?, error
    output
  end

  # OpenCode 1.x has `export`; the stub records any `api` call it should never receive.
  def stub_opencode(directory, document)
    executable = File.join(directory, 'opencode')
    export = write_export(directory, document, name: 'stub-export.json')
    File.write(executable, <<~SH)
      #!/bin/sh
      [ "$1" = --version ] && { echo 1.18.31; exit 0; }
      [ "$1" = api ] && { touch #{File.join(directory, 'api-called')}; exit 1; }
      cat #{export}
    SH
    File.chmod(0o755, executable)
  end

  def stub_environment(directory)
    { 'PATH' => "#{directory}:#{ENV.fetch('PATH')}" }
  end
end

class OpencodeSinceTimeTest < Minitest::Test
  include OpencodeUsageFixture

  def test_keeps_a_response_after_a_cutoff_in_the_same_second
    Dir.mktmpdir do |directory|
      millis = 1_789_660_292_357
      file = same_second_export(directory, millis)
      cutoff = Time.at(Rational(millis - 100, 1000)).utc.iso8601(3)

      output = report('--host', 'opencode', '--file', file, '--since-time', cutoff)

      assert_metric output, 'Input', 475
    end
  end

  def test_refuses_to_undercount_a_response_without_an_identity_or_parent_turn
    %i[id parent].each do |missing|
      Dir.mktmpdir do |directory|
        file = same_second_export(directory, 1_789_660_292_357, missing:)
        args = ['usage', '--host', 'opencode', '--file', file, '--commit', COMMIT,
                '--contribution', 'implementation', '--since-time', '2026-09-17T15:51:32.057Z']
        output, error, status = Open3.capture3(CLEAR, *COMMAND, *args)

        assert_equal [false, '', true],
                     [status.success?, output, error.include?('--since-time cannot scope incomplete native sources')]
      end
    end
  end

  private

  def same_second_export(directory, millis, missing: nil)
    later = assistant_message('resp-new', NEW_USER, millis - 1, millis, tokens(475, 0, 20))
    earlier = assistant_message(missing == :id ? nil : 'resp-earlier', missing == :parent ? nil : NEW_USER,
                                millis - 200, millis - 157,
                                tokens(900, 0, 20))
    document = single_fixture(later)
    document['messages'].insert(1, earlier)
    write_export(directory, document)
  end
end

class OpencodeUsageTest < Minitest::Test
  include OpencodeUsageFixture

  def test_counts_each_response_once_from_the_latest_turn
    Dir.mktmpdir do |directory|
      output = report('--host', 'opencode', '--file', write_export(directory, latest_fixture))
      assert_includes output, ROW
      assert_includes output, '1 responses'
      assert_includes output.split('<details>').first, 'latest user turn'
      refute_includes output, '| 900 | 0 | 20 |'
      refute_match(/SENSITIVE|resp-|msg-/, output)
    end
  end

  def test_reports_versions_cost_limits_and_scope
    Dir.mktmpdir do |directory|
      output = report('--host', 'opencode', '--file', write_export(directory, latest_fixture))
      assert_includes output, 'OpenCode source versions: 1.18.31'
      assert_includes output, 'Input excludes cache reads and writes'
      assert_metric output, 'USD estimate', 'UNKNOWN'
      assert_includes output, 'OpenCode recorded cost missing or invalid'
      assert_includes output, '2026-'
    end
  end

  def test_selects_all_or_explicit_turns
    Dir.mktmpdir do |directory|
      file = write_export(directory, latest_fixture)
      assert_includes report('--host', 'opencode', '--file', file, '--all-turns'), '| Input | 1375 |'
      assert_includes report('--host', 'opencode', '--file', file, '--turn', OLD_USER), '| Input | 900 |'
      assert_includes report('--host', 'opencode', '--file', file, '--turn', NEW_USER), ROW
    end
  end

  def test_discovers_the_session_through_host_context
    Dir.mktmpdir do |directory|
      stub_opencode(directory, latest_fixture)
      env = stub_environment(directory).merge('OPENCODE_SESSION_ID' => SESSION)
      output = report(environment: env)
      assert_includes output, ROW
      assert_includes output, 'host context'
      refute_includes output, SESSION
    end
  end

  def test_explicit_session_exports_without_a_file
    Dir.mktmpdir do |directory|
      stub_opencode(directory, latest_fixture)
      output = report('--host', 'opencode', '--session', SESSION, environment: stub_environment(directory))
      assert_includes output, ROW
      assert_includes output, 'explicit files'
      refute_includes output, SESSION
    end
  end

  def test_a_failed_1x_export_never_tries_the_v2_api
    Dir.mktmpdir do |directory|
      stub_opencode(directory, latest_fixture)
      File.delete(File.join(directory, 'stub-export.json'))
      output = report('--host', 'opencode', '--session', SESSION, environment: stub_environment(directory))
      assert_includes output, 'OpenCode export failed'
      refute_path_exists File.join(directory, 'api-called')
    end
  end

  def test_an_unreadable_version_keeps_the_1x_export
    Dir.mktmpdir do |directory|
      stub_opencode(directory, latest_fixture)
      executable = File.join(directory, 'opencode')
      File.write(executable, File.read(executable).sub('echo 1.18.31; exit 0', 'exit 1'))
      output = report('--host', 'opencode', '--session', SESSION, environment: stub_environment(directory))
      assert_includes output, ROW
      refute_path_exists File.join(directory, 'api-called')
    end
  end

  def test_openai_provider_responses_are_never_priced_from_cache_inclusive_rates
    Dir.mktmpdir do |directory|
      priced = assistant_message('resp-new', NEW_USER, 1_789_660_287_053, 1_789_660_292_357,
                                 tokens(100_000, 10_000, 1_000))
      priced['info'].merge!('providerID' => 'openai', 'modelID' => 'gpt-5.6-sol')
      document = single_fixture(priced).tap { |export| export['info']['model']['id'] = 'gpt-5.6-sol' }
      output = report('--host', 'opencode', '--file', write_export(directory, document))
      assert_metric output, 'USD estimate', 'UNKNOWN'
      assert_includes output, 'OpenCode recorded cost missing or invalid'
      refute_match(/\$0\.384000|developers\.openai\.com/, output)
    end
  end

  def test_configured_model_falls_back_to_unknown
    Dir.mktmpdir do |directory|
      document = latest_fixture
      document['info'].delete('model')
      output = report('--host', 'opencode', '--file', write_export(directory, document))
      assert_metric output, 'Configured model', 'UNKNOWN'
      assert_metric output, 'Routed model', 'routed-model'
      assert_metric output, 'Input', 475
    end
  end
end

# Google's list prices count thinking inside output; OpenCode reports reasoning beside it.
class OpencodeGooglePricingTest < Minitest::Test
  include OpencodeUsageFixture
  include MetricAssert

  def test_google_provider_responses_are_never_priced_from_google_rates
    Dir.mktmpdir do |directory|
      gemini = assistant_message('resp-new', NEW_USER, 1_789_660_287_053, 1_789_660_292_357,
                                 tokens(1_000, 2_000, 300, reasoning: 100))
      gemini['info'].merge!('providerID' => 'google', 'modelID' => 'gemini-4-neon')
      document = single_fixture(gemini).tap { |export| export['info']['model']['id'] = 'gemini-4-neon' }
      output = report('--host', 'opencode', '--file', write_export(directory, document))
      assert_metric output, 'USD estimate', 'UNKNOWN'
      assert_includes output, 'OpenCode recorded cost missing or invalid'
      refute_includes output, 'Google Gemini API'
    end
  end
end

module OpencodeRecordedCostFixture
  include OpencodeUsageFixture

  NOTE = 'OpenCode recorded estimated USD; not an invoice.'
  UNAVAILABLE = 'OpenCode recorded cost missing or invalid'
  CONFLICT = 'OpenCode recorded cost conflicted across copies'
  RESPONSE_CONFLICT = 'OpenCode response copies conflicted'
  UNMEASURED = 'OpenCode recorded cost unavailable without readable token counters'

  private

  def anthropic_document(*messages)
    { 'info' => { 'version' => '1.18.31', 'model' => { 'id' => 'claude-opus-5-5' } },
      'messages' => [user_message(NEW_USER, 1_789_660_287_052), *messages] }
  end

  def anthropic_message(identity, parent, message_tokens, cost:, model: 'claude-opus-5-5')
    message = assistant_message(identity, parent, 1_789_660_287_053, 1_789_660_292_357, message_tokens)
    message['info'].merge!('providerID' => 'anthropic', 'modelID' => model, 'variant' => 'high')
    message['info']['cost'] = cost unless cost == :missing
    message
  end

  def assert_priced_anthropic(output, usd)
    assert_metric output, 'USD estimate', usd
    assert_includes output, NOTE
    refute_includes output, UNAVAILABLE
    refute_includes output, 'Anthropic API list prices'
    refute_includes output, 'Billing speed UNKNOWN'
  end

  def assert_unpriced_anthropic(output)
    assert_metric output, 'USD estimate', 'UNKNOWN'
    assert_includes output, UNAVAILABLE
    refute_includes output, NOTE
    refute_includes output, 'partial'
    refute_includes output, 'Billing speed UNKNOWN'
  end

  def assert_anthropic_tokens(output)
    assert_metric output, 'Input', 475
    assert_metric output, 'Cached input', 700
    assert_metric output, 'Output', 150
    assert_metric output, 'Reasoning output', 5
    assert_metric output, 'Cache writes', 25
  end

  def pr_usage_detail(data)
    Shaka::UsageDetails.new('note' => data.fetch('note'), 'records' => [data.fetch('record')]).detail
  end
end

class OpencodeRecordedCostTest < Minitest::Test
  include OpencodeRecordedCostFixture

  def test_sums_recorded_anthropic_costs_with_host_estimate_note_and_unchanged_tokens
    Dir.mktmpdir do |directory|
      doc = anthropic_document(anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100, write: 25), cost: 0.04),
                               anthropic_message('resp-2', NEW_USER, tokens(75, 200, 50, reasoning: 5), cost: 0.085))
      output = report('--host', 'opencode', '--file', write_export(directory, doc))
      assert_priced_anthropic(output, '$0.125000')
      assert_anthropic_tokens(output)
    end
  end

  def test_zero_recorded_cost_is_reported_as_zero_usd
    Dir.mktmpdir do |directory|
      doc = anthropic_document(anthropic_message('resp-1', NEW_USER, tokens(100, 0, 20), cost: 0))
      output = report('--host', 'opencode', '--file', write_export(directory, doc))
      assert_priced_anthropic(output, '$0.000000')
    end
  end

  def test_missing_or_invalid_cost_on_any_selected_response_keeps_usd_unknown
    [:missing, nil, '0.05', -0.01, true].each do |bad_cost|
      Dir.mktmpdir do |directory|
        doc = anthropic_document(anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.04),
                                 anthropic_message('resp-2', NEW_USER, tokens(75, 200, 50), cost: bad_cost))
        output = report('--host', 'opencode', '--file', write_export(directory, doc))
        assert_unpriced_anthropic(output)
        assert_metric output, 'Input', 475
      end
    end
  end

  def test_missing_cost_in_another_model_column_keeps_the_whole_selection_unknown
    Dir.mktmpdir do |directory|
      first = anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), model: 'claude-sonnet-5-5', cost: 0.03)
      second = anthropic_message('resp-2', NEW_USER, tokens(75, 200, 50), model: 'claude-opus-5-5', cost: :missing)
      output = report('--host', 'opencode', '--file', write_export(directory, anthropic_document(first, second)))
      assert_metric output, 'USD estimate', 'UNKNOWN', 'UNKNOWN'
      assert_includes output, UNAVAILABLE
      refute_includes output, NOTE
      refute_includes output, '$0.030000'
    end
  end

  def test_unpriced_earlier_turn_does_not_block_pricing_a_later_selected_turn
    Dir.mktmpdir do |directory|
      doc = { 'info' => { 'version' => '1.18.31', 'model' => { 'id' => 'claude-opus-5-5' } },
              'messages' => [user_message(OLD_USER, 1_789_660_200_000),
                             anthropic_message('resp-old', OLD_USER, tokens(900, 0, 20), cost: :missing),
                             user_message(NEW_USER, 1_789_660_287_052),
                             anthropic_message('resp-new', NEW_USER, tokens(400, 500, 100), cost: 0.08)] }
      file = write_export(directory, doc)
      assert_priced_anthropic(report('--host', 'opencode', '--file', file), '$0.080000')
      assert_unpriced_anthropic(report('--host', 'opencode', '--file', file, '--all-turns'))
    end
  end

  def test_json_report_carries_recorded_usd_and_note_for_pr_usage_table
    Dir.mktmpdir do |directory|
      doc = anthropic_document(anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.12))
      data = JSON.parse(report('--host', 'opencode', '--file', write_export(directory, doc), '--format', 'json'))
      detail = pr_usage_detail(data)
      assert_equal '$0.120000', data.fetch('columns').first.fetch('usd')
      assert_equal '$0.12', detail.fetch('estimate')
      assert_includes detail.fetch('body'), NOTE
    end
  end
end

class OpencodeCostEdgeCasesTest < Minitest::Test
  include OpencodeRecordedCostFixture

  def test_conflicting_recorded_costs_invalidate_usd_but_keep_matching_tokens_and_metadata
    [0.09, :missing].each do |other_cost|
      Dir.mktmpdir do |directory|
        files = conflicting_cost_files(directory, other_cost)
        output = report('--host', 'opencode', '--file', files[0], '--file', files[1])
        assert_cost_conflict_kept_tokens(output)
      end
    end
  end

  def test_since_time_succeeds_across_a_cost_only_conflict_on_either_side_of_the_cutoff
    Dir.mktmpdir do |directory|
      files = two_response_conflict_files(directory)
      included = since_time_report(files, '2026-09-17T15:51:32.000Z')
      assert_metric included, 'USD estimate', 'UNKNOWN'
      assert_includes included, CONFLICT
      assert_metric included, 'Input', 475
      excluded = since_time_report(files, '2026-09-17T15:51:33.000Z')
      assert_priced_anthropic(excluded, '$0.080000')
      assert_metric excluded, 'Input', 75
    end
  end

  def test_counterless_response_stays_unknown_and_never_double_counts_on_pr_refresh
    Dir.mktmpdir do |directory|
      first = json_report_for(directory, anthropic_message('resp-1', NEW_USER, {}, cost: 0.12), name: 'first.json')
      second = json_report_for(directory, anthropic_message('resp-1', NEW_USER, {}, cost: 0.12),
                               name: 'second.json', commit: "#{COMMIT},#{'b' * 40}")
      assert_equal 'UNKNOWN', first.dig('columns', 0, 'usd')
      assert_includes first.fetch('note'), UNMEASURED
      detail, = carry_usage(first, second)
      assert_equal 'UNKNOWN', detail.fetch('estimate')
    end
  end

  def test_counterless_refresh_after_measured_report_preserves_tokens_without_doubling_usd
    Dir.mktmpdir do |directory|
      first = json_report_for(directory, anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.12),
                              name: 'measured.json')
      second = json_report_for(directory, anthropic_message('resp-1', NEW_USER, {}, cost: 0.12),
                               name: 'degraded.json', commit: "#{COMMIT},#{'b' * 40}")
      detail, = carry_usage(first, second)
      assert_equal '$0.12+ (some implementation cost not counted)', detail.fetch('estimate')
      assert_includes detail.fetch('body'), '| 400+ | 500+ | 100+ |'
      assert_includes detail.fetch('body'), UNMEASURED
    end
  end

  def test_conflicting_costs_in_one_export_invalidate_usd_in_either_order
    [[0.04, :missing], [:missing, 0.04], [0.04, 0.09]].each do |first_cost, second_cost|
      Dir.mktmpdir do |directory|
        file = single_export_conflict_file(directory, first_cost, second_cost)
        assert_cost_conflict_kept_tokens(report('--host', 'opencode', '--file', file))
        assert_cost_conflict_kept_tokens(report('--host', 'opencode', '--file', file,
                                                '--since-time', '2026-09-17T15:51:32.000Z'))
      end
    end
  end

  private

  def json_report_for(directory, message, name:, commit: COMMIT)
    file = write_export(directory, anthropic_document(message), name:)
    JSON.parse(report('--host', 'opencode', '--file', file, '--format', 'json', '--commit', commit))
  end

  def single_export_conflict_file(directory, first_cost, second_cost)
    first = anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: first_cost)
    second = anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: second_cost)
    write_export(directory, anthropic_document(first, second))
  end

  def since_time_report(files, cutoff)
    report('--host', 'opencode', '--file', files[0], '--file', files[1], '--since-time', cutoff)
  end

  def conflicting_cost_files(directory, other_cost)
    first = anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.04)
    second = anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: other_cost)
    [write_export(directory, anthropic_document(first)),
     write_export(directory, anthropic_document(second), name: 'second.json')]
  end

  def two_response_conflict_files(directory)
    earlier1 = anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.04)
    earlier2 = anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.09)
    later = anthropic_message('resp-2', NEW_USER, tokens(75, 200, 50), cost: 0.08)
    later['info']['time'] = { 'created' => 1_789_660_293_000, 'completed' => 1_789_660_294_000 }
    [write_export(directory, anthropic_document(earlier1, later)),
     write_export(directory, anthropic_document(earlier2, later), name: 'second.json')]
  end

  def carry_usage(first, second)
    body = "<!-- shaka:begin -->\n#{pr_usage_detail(first).fetch('body')}\n<!-- shaka:end -->"
    carried, stats = Shaka::UsageRecords.carry({ 'usage' => { 'note' => '', 'records' => [second['record']] } }, body)
    [Shaka::UsageDetails.new(carried.fetch('usage')).detail, stats]
  end

  def assert_cost_conflict_kept_tokens(output)
    assert_metric output, 'USD estimate', 'UNKNOWN'
    assert_includes output, CONFLICT
    refute_includes output, NOTE
    assert_metric output, 'Configured model', 'claude-opus-5-5'
    assert_metric output, 'Input', 400
    assert_metric output, 'Cached input', 500
    assert_metric output, 'Output', 100
    assert_includes output, '2026-09-17T15:51:32.357Z through 2026-09-17T15:51:32.357Z'
  end
end

class OpencodeJournalCostTest < Minitest::Test
  include OpencodeRecordedCostFixture

  class StubGitHub
    attr_reader :repository, :number, :comments

    def initialize
      @repository = 'owner/repo'
      @number = 12
      @comments = []
    end

    def api_list(_path) = @comments.dup
    def verify_rendering(_body) = ''
    def graphql(_query, id:) = { 'minimizeComment' => { 'minimizedComment' => { 'isMinimized' => true, 'id' => id } } }

    def api(path, method: 'GET', fields: {})
      return { 'permission' => 'write', 'user' => { 'login' => 'writer' } } if path.include?('/permission')
      return { 'head' => { 'sha' => COMMIT } } if path.include?('/pulls/')
      raise "unexpected #{method}" unless method == 'POST'

      id = @comments.size + 1
      entry = fields.transform_keys(&:to_s).merge(
        'id' => id, 'node_id' => "IC_#{id}", 'html_url' => "https://github.com/owner/repo/pull/12#issuecomment-#{id}",
        'user' => { 'login' => 'writer' }
      )
      @comments << entry
      entry
    end
  end

  def test_journal_publish_and_collect_keep_mixed_selection_unknown
    Dir.mktmpdir do |directory|
      doc = anthropic_document(anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.12),
                               anthropic_message('resp-2', NEW_USER, tokens(75, 200, 50), cost: :missing))
      detail = publish_and_render(directory, doc)
      assert_equal 'UNKNOWN', detail.fetch('estimate')
      assert_includes detail.fetch('body'), UNAVAILABLE
      refute_includes detail.fetch('body'), NOTE
      assert_includes detail.fetch('body'), '| 475 | 700 | 150 |'
    end
  end

  def test_journal_publish_and_collect_sum_valid_costs_once_across_overlapping_retries
    Dir.mktmpdir do |directory|
      doc = anthropic_document(anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.04),
                               anthropic_message('resp-2', NEW_USER, tokens(75, 200, 50), cost: 0.086))
      detail = publish_and_render(directory, doc, repeat: true)
      assert_equal '$0.13', detail.fetch('estimate')
      assert_includes detail.fetch('body'), NOTE
      refute_includes detail.fetch('body'), UNAVAILABLE
      assert_includes detail.fetch('body'), '| 475 | 700 | 150 |'
    end
  end

  # Separate snapshots follow the journal's first-price invariant: an earlier clean snapshot keeps
  # its price when a later snapshot adds an unpriced response, rendering a lower bound (`+`).
  def test_journal_keeps_prior_priced_snapshot_as_lower_bound_across_separate_publishes
    Dir.mktmpdir do |directory|
      clean, mixed = clean_and_mixed_exports(directory)
      [[clean, mixed], [mixed, clean]].each do |order|
        detail = publish_sequence(order)
        assert_equal '$0.12+ (some implementation cost not counted)', detail.fetch('estimate')
        assert_includes detail.fetch('body'), '| 475 | 700 | 150 |'
      end
    end
  end

  def test_journal_handles_in_file_cost_conflict_in_either_order
    [[0.04, :missing], [:missing, 0.04]].each do |first_cost, second_cost|
      Dir.mktmpdir do |directory|
        detail = publish_and_render(directory, in_file_conflict_doc(first_cost, second_cost))
        assert_equal 'UNKNOWN', detail.fetch('estimate')
        assert_includes detail.fetch('body'), CONFLICT
        refute_includes detail.fetch('body'), UNAVAILABLE
        assert_includes detail.fetch('body'), '| 475 | 700 | 150 |'
      end
    end
  end

  private

  def in_file_conflict_doc(first_cost, second_cost)
    anthropic_document(anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: first_cost),
                       anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: second_cost),
                       anthropic_message('resp-2', NEW_USER, tokens(75, 200, 50), cost: 0.08))
  end

  def clean_and_mixed_exports(directory)
    first = anthropic_message('resp-1', NEW_USER, tokens(400, 500, 100), cost: 0.12)
    second = anthropic_message('resp-2', NEW_USER, tokens(75, 200, 50), cost: :missing)
    [write_export(directory, anthropic_document(first), name: 'clean.json'),
     write_export(directory, anthropic_document(first, second), name: 'mixed.json')]
  end

  def publish_sequence(files)
    journal = Shaka::UsageJournal.new(StubGitHub.new, identity: 'id')
    files.each { |file| journal.publish(opencode_usage(file).response_records, event: 'commit') }
    Shaka::UsageDetails.new('note' => '', 'records' => journal.collect.fetch('records')).detail
  end

  def publish_and_render(directory, doc, repeat: false)
    file = write_export(directory, doc)
    publish_sequence(repeat ? [file, file] : [file])
  end

  def opencode_usage(file)
    Shaka::Usage.new(host: 'opencode', files: [file], turns: [], all_turns: false,
                     commit: COMMIT, contribution: 'implementation')
  end
end

class OpencodeCounterConflictCostTest < Minitest::Test
  include OpencodeRecordedCostFixture

  def test_token_conflict_with_sibling_keeps_all_usd_unknown_and_refuses_since_time
    counter_conflict_pairs.each do |first_tokens, first_cost, second_tokens, second_cost|
      Dir.mktmpdir do |directory|
        file = write_export(directory, conflict_sibling_doc(first_tokens, first_cost, second_tokens, second_cost))
        assert_markdown_and_json_unknown(file)
        assert_journal_unknown(file)
        assert_since_time_refused(file)
      end
    end
  end

  private

  def counter_conflict_pairs
    [[[tokens(100, 0, 20), 0.05], [tokens(200, 0, 20), :missing]],
     [[tokens(100, 0, 20), 0.05], [tokens(200, 0, 20), 0.05]]].flat_map do |pair|
      [pair.flatten, pair.reverse.flatten]
    end
  end

  def conflict_sibling_doc(first_tokens, first_cost, second_tokens, second_cost)
    clean = anthropic_message('resp-a', NEW_USER, tokens(400, 500, 100), cost: 0.12)
    b1 = anthropic_message('resp-b', NEW_USER, first_tokens, model: 'claude-sonnet-5-5', cost: first_cost)
    b2 = anthropic_message('resp-b', NEW_USER, second_tokens, model: 'claude-sonnet-5-5', cost: second_cost)
    anthropic_document(clean, b1, b2)
  end

  def assert_markdown_and_json_unknown(file)
    markdown = report('--host', 'opencode', '--file', file)
    assert_metric markdown, 'USD estimate', 'UNKNOWN', 'UNKNOWN'
    assert_metric markdown, 'Input', '400', 'UNKNOWN'
    assert_includes markdown, 'Conflicting response copies'
    assert_conflict_reason(markdown)
    data = JSON.parse(report('--host', 'opencode', '--file', file, '--format', 'json'))
    assert_equal(%w[UNKNOWN UNKNOWN], data.fetch('columns').map { |column| column.fetch('usd') })
  end

  def assert_journal_unknown(file)
    journal = Shaka::UsageJournal.new(OpencodeJournalCostTest::StubGitHub.new, identity: 'id')
    usage = Shaka::Usage.new(host: 'opencode', files: [file], turns: [], all_turns: false,
                             commit: COMMIT, contribution: 'implementation')
    journal.publish(usage.response_records, event: 'commit')
    detail = Shaka::UsageDetails.new('note' => '', 'records' => journal.collect.fetch('records')).detail
    assert_equal 'UNKNOWN', detail.fetch('estimate')
    assert_conflict_reason(detail.fetch('body'))
  end

  def assert_conflict_reason(text)
    assert_includes text, RESPONSE_CONFLICT
    refute_includes text, CONFLICT
    refute_includes text, NOTE
  end

  def assert_since_time_refused(file)
    _out, error, status = Open3.capture3(CLEAR, *COMMAND, 'usage', '--host', 'opencode', '--file', file,
                                         '--commit', COMMIT, '--contribution', 'implementation',
                                         '--since-time', '2026-09-17T15:51:32.000Z')
    refute_predicate status, :success?
    assert_includes error, '--since-time cannot scope incomplete native sources.'
  end
end

module OpencodeV2UsageFixture
  include OpencodeUsageFixture

  private

  def v2_user(identity, created)
    { 'type' => 'user', 'id' => identity, 'time' => { 'created' => created }, 'text' => 'SENSITIVE-TASK' }
  end

  def v2_assistant(identity, created, completed, message_tokens)
    { 'type' => 'assistant', 'id' => identity, 'agent' => 'build',
      'model' => { 'id' => 'routed-model', 'providerID' => 'opencode', 'variant' => 'medium' },
      'tokens' => message_tokens.except('total'), 'cost' => 0.01,
      'time' => { 'created' => created, 'completed' => completed },
      'content' => [{ 'type' => 'text', 'text' => 'SENSITIVE-REPLY' }] }
  end

  # A running compaction has no tokens yet; completed and failed ones report them.
  def v2_compaction(identity, message_tokens = nil)
    compaction = { 'type' => 'compaction', 'id' => identity, 'status' => message_tokens ? 'completed' : 'running',
                   'time' => { 'created' => 1_789_660_292_358 }, 'summary' => 'SENSITIVE-SUMMARY' }
    return compaction unless message_tokens

    model = { 'id' => 'routed-model', 'providerID' => 'opencode', 'variant' => 'medium' }
    compaction.merge('tokens' => message_tokens.except('total'), 'model' => model)
  end

  def v2_fixture
    { 'data' => { 'info' => { 'id' => SESSION, 'model' => { 'id' => 'session-model' } },
                  'messages' => [
                    v2_user(OLD_USER, 1_789_660_200_000),
                    v2_assistant('resp-old', 1_789_660_200_001, 1_789_660_200_002, tokens(900, 0, 20)),
                    v2_user(NEW_USER, 1_789_660_287_052),
                    v2_assistant('resp-new', 1_789_660_287_053, 1_789_660_292_357,
                                 tokens(475, 9201, 314, reasoning: 5)),
                    { 'type' => 'idle', 'id' => 'msg-idle', 'time' => { 'created' => 1_789_660_292_358 } }
                  ] } }
  end

  # OpenCode v2 removed `export`; its API reports the session through `opencode api get`.
  def stub_opencode_v2(directory, document)
    executable = File.join(directory, 'opencode')
    export = write_export(directory, document, name: 'stub-export.json')
    route = "/api/experimental/session/#{SESSION}/export"
    File.write(executable, <<~SH)
      #!/bin/sh
      [ "$1" = --version ] && { echo opencode v2.0.32; exit 0; }
      [ "$1 $2 $3" = "api get #{route}" ] || exit 1
      cat #{export}
    SH
    File.chmod(0o755, executable)
  end
end

class OpencodeV2UsageTest < Minitest::Test
  include OpencodeV2UsageFixture

  V2_ROW = ROW.sub('| Native total | 9995 |', '| Native total | UNKNOWN |')

  def test_reads_a_discovered_session_through_the_v2_api
    Dir.mktmpdir do |directory|
      stub_opencode_v2(directory, v2_fixture)
      output = report(environment: stub_environment(directory).merge('OPENCODE_SESSION_ID' => SESSION))
      assert_includes output, V2_ROW
      assert_includes output, '1 responses'
      assert_metric output, 'USD estimate', '$0.010000'
      assert_includes output, 'OpenCode recorded estimated USD; not an invoice.'
      refute_includes output, 'OpenCode export failed'
      refute_match(/SENSITIVE|resp-|msg-|#{SESSION}/o, output)
    end
  end

  def test_assigns_each_response_to_the_preceding_user_message
    Dir.mktmpdir do |directory|
      file = write_export(directory, v2_fixture)
      assert_includes report('--host', 'opencode', '--file', file), V2_ROW
      assert_includes report('--host', 'opencode', '--file', file, '--turn', OLD_USER), '| Input | 900 |'
      all = report('--host', 'opencode', '--file', file, '--all-turns')
      assert_includes all, '| Input | 1375 |'
      assert_metric all, 'USD estimate', '$0.020000'
    end
  end

  def test_a_response_before_any_user_message_has_no_turn
    Dir.mktmpdir do |directory|
      document = v2_fixture
      document['data']['messages'].unshift(v2_assistant('resp-orphan', 1, 2, tokens(7, 0, 1)))
      output = report('--host', 'opencode', '--file', write_export(directory, document), '--all-turns')
      assert_includes output, '| Input | 1375 |'
      assert_includes output, 'Unreadable or unidentifiable records'
    end
  end

  def test_counts_a_billed_compaction_in_its_turn
    Dir.mktmpdir do |directory|
      document = v2_fixture
      document['data']['messages'].push(v2_compaction('compaction-new', tokens(25, 100, 50)),
                                        v2_compaction('compaction-running'))
      output = report('--host', 'opencode', '--file', write_export(directory, document))
      assert_includes output, '2 responses'
      assert_metric output, 'Input', 500
      assert_metric output, 'USD estimate', 'UNKNOWN'
      refute_includes output, 'SENSITIVE'
    end
  end

  def test_billed_compaction_with_cost_is_summed_with_assistant_cost
    Dir.mktmpdir do |directory|
      document = v2_fixture
      compaction = v2_compaction('compaction-new', tokens(25, 100, 50)).merge('cost' => 0.005)
      document['data']['messages'].push(compaction)
      output = report('--host', 'opencode', '--file', write_export(directory, document))
      assert_metric output, 'USD estimate', '$0.015000'
      assert_includes output, 'OpenCode recorded estimated USD; not an invoice.'
    end
  end

  def test_skips_an_interrupted_response_that_reports_no_tokens
    Dir.mktmpdir do |directory|
      document = v2_fixture
      interrupted = v2_assistant('resp-interrupted', 1_789_660_292_360, 1_789_660_292_361, tokens(0, 0, 0))
      interrupted = interrupted.except('tokens').merge('finish' => 'error', 'error' => { 'type' => 'aborted' })
      document['data']['messages'].push(interrupted)
      output = report('--host', 'opencode', '--file', write_export(directory, document))
      assert_includes output, V2_ROW
      assert_includes output, '1 responses'
    end
  end

  def test_a_v2_export_without_a_message_list_is_unreadable
    Dir.mktmpdir do |directory|
      output = report('--host', 'opencode', '--file', write_export(directory, { 'data' => { 'messages' => 'x' } }))
      assert_includes output, 'Responses: UNKNOWN'
      assert_includes output, 'Unreadable or unidentifiable records'
    end
  end
end

class OpencodeUsageFailuresTest < Minitest::Test
  include OpencodeUsageFixture

  def test_missing_token_fields_stay_unknown_without_zero_inflation
    Dir.mktmpdir do |directory|
      broken = tokens(100, 40, 20)
      broken['cache'].delete('read')
      message = assistant_message('resp-new', NEW_USER, 1_789_660_287_053, 1_789_660_292_357, broken)
      output = report('--host', 'opencode', '--file', write_export(directory, single_fixture(message)))
      assert_metric output, 'Input', 100
      assert_metric output, 'Cached input', 'UNKNOWN'
      assert_metric output, 'Native total', 160
      refute_includes output, 'SENSITIVE'
    end
  end

  def test_conflicting_copies_of_a_response_mark_counts_unknown
    Dir.mktmpdir do |directory|
      first = assistant_message('resp-new', NEW_USER, 1_789_660_287_053, 1_789_660_292_357, tokens(475, 0, 20))
      second = assistant_message('resp-new', NEW_USER, 1_789_660_287_053, 1_789_660_292_357, tokens(100, 0, 20))
      args = ['--host', 'opencode', '--file', write_export(directory, single_fixture(first)),
              '--file', write_export(directory, single_fixture(second), name: 'second.json')]
      output = report(*args)
      assert_metric output, 'Input', 'UNKNOWN'
      assert_includes output, 'Conflicting response copies'
      refute_includes output, '| 475 |'
    end
  end

  def test_malformed_export_is_disclosed_without_printing_transcripts
    Dir.mktmpdir do |directory|
      file = File.join(directory, 'export.json')
      File.write(file, '{"messages": [SENSITIVE-INCOMPLETE')
      output = report('--host', 'opencode', '--file', file)
      assert_includes output, 'Responses: UNKNOWN'
      assert_includes output, 'Unreadable or unidentifiable records'
      refute_includes output, 'SENSITIVE'
    end
  end

  def test_time_that_is_not_an_object_is_disclosed_as_unreadable
    Dir.mktmpdir do |directory|
      user = user_message(NEW_USER, 0)
      user['info']['time'] = 'bad'
      message = assistant_message('resp-new', NEW_USER, 0, 0, tokens(475, 0, 20))
      message['info']['time'] = 5
      output = report('--host', 'opencode', '--file', write_export(directory, { 'messages' => [user, message] }))
      assert_includes output, 'Native usage is PARTIAL'
      assert_includes output, 'Unreadable or unidentifiable records'
      refute_includes output, 'SENSITIVE'
    end
  end

  def test_failed_export_stays_unknown
    Dir.mktmpdir do |directory|
      executable = File.join(directory, 'opencode')
      File.write(executable, "#!/bin/sh\necho 'no such session' >&2\nexit 1\n")
      File.chmod(0o755, executable)
      output = report('--host', 'opencode', '--session', SESSION, environment: stub_environment(directory))
      assert_includes output, 'Responses: UNKNOWN'
      assert_includes output, 'OpenCode export failed'
      refute_includes output, 'Unreadable or unidentifiable records'
    end
  end

  def test_rejects_an_invalid_session_without_calling_opencode
    Dir.mktmpdir do |directory|
      sentinel = File.join(directory, 'called')
      executable = File.join(directory, 'opencode')
      File.write(executable, "#!/bin/sh\ntouch #{sentinel}\n")
      File.chmod(0o755, executable)
      output = report('--host', 'opencode', '--session', '../../etc/passwd', environment: stub_environment(directory))
      assert_includes output, 'Pass an OpenCode session with --session ID'
      refute_path_exists sentinel
    end
  end

  def test_missing_session_context_names_the_session_flag
    Dir.mktmpdir do |directory|
      executable = File.join(directory, 'opencode')
      File.write(executable, "#!/bin/sh\nexit 1\n")
      File.chmod(0o755, executable)
      output = report('--host', 'opencode', environment: stub_environment(directory))
      assert_includes output, 'Responses: UNKNOWN'
      assert_includes output, 'Gaps: Pass an OpenCode session with --session ID.'
      refute_includes output, 'ID..'
    end
  end
end
