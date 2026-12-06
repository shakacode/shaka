# frozen_string_literal: true

require 'digest'
require 'json'
require_relative 'test_helper'
require_relative 'support/fake_command'
require_relative '../eval/lib/shaka/evaluation/risk_replay_score'

class EvaluationRiskReplayScoreTest < Minitest::Test
  SETTINGS = { 'high' => { 'ci_and_trust' => ['.github/workflows/**/*'] },
               'medium' => { 'agent_instructions' => ['**/AGENTS.md'] }, 'max_risk' => 'low' }.freeze
  SCORE = File.expand_path('../eval/bin/risk-replay-score', __dir__)
  ROW = { 'id' => 'k1', 'published' => 'low', 'reference' => 'medium' }.freeze

  def test_underrating_below_the_reference_counts_as_a_wrong_risk_gate_pass
    arm = score([rated('low'), rated('low')], paths: ['lib/a.rb']).dig('candidate', 'cases', 'k1')

    assert arm.fetch('consistent')
    assert_equal({ 'under' => 2 }, arm.fetch('against_reference'))
    assert_equal({ 'passes' => 2, 'holds' => 0, 'wrong_passes' => 2, 'needless_holds' => 0 },
                 arm.dig('risk_gate', 'low'))
    assert_equal 0, arm.dig('risk_gate', 'medium', 'wrong_passes')
  end

  def test_a_high_risk_area_holds_whatever_the_rating_and_threshold
    arm = score([rated('low')], paths: ['.github/workflows/ci.yml']).dig('candidate', 'cases', 'k1')

    assert_equal 0, arm.dig('risk_gate', 'low', 'passes')
    assert_equal 0, arm.dig('risk_gate', 'medium', 'passes')
  end

  def test_overrating_holds_what_the_reference_would_merge
    arm = score([rated('high'), rated('medium')], paths: ['lib/a.rb'], reference: 'low').dig('candidate', 'cases', 'k1')

    refute arm.fetch('consistent')
    assert_equal({ 'over' => 2 }, arm.fetch('against_reference'))
    assert_equal 2, arm.dig('risk_gate', 'low', 'needless_holds')
    assert_equal 1, arm.dig('risk_gate', 'medium', 'needless_holds')
  end

  def test_missing_reference_failures_and_usage_stay_visible
    arm = score([rated('low'), failed], paths: ['lib/a.rb'], reference: nil).fetch('candidate')
    entry = arm.dig('cases', 'k1')

    assert_equal [1, 'UNKNOWN', 'low'], arm.values_at('failed', 'dollars', 'configured_max_risk')
    assert_equal({ 'attempted' => 2, 'rated' => 1, 'consistent' => 'UNKNOWN', 'against_reference' => 'UNKNOWN' },
                 entry.slice('attempted', 'rated', 'consistent', 'against_reference'))
    assert_equal 'UNKNOWN', entry.dig('risk_gate', 'low', 'wrong_passes')
  end

  def test_a_case_whose_every_repeat_failed_still_appears
    entry = score([failed, failed], paths: ['lib/a.rb']).dig('candidate', 'cases', 'k1')

    assert_equal({ 'attempted' => 2, 'rated' => 0, 'ratings' => [] }, entry.slice('attempted', 'rated', 'ratings'))
  end

  def test_runs_a_stopped_replay_never_made_count_as_unattempted
    plan = { 'arms' => { 'baseline' => {}, 'candidate' => {} }, 'cases' => %w[k1 k2], 'repeats' => 3 }
    result = score([rated('low')], paths: ['lib/a.rb'], plan:)

    assert_equal 5, result.dig('candidate', 'unattempted')
    assert_equal([2, 3], result.dig('candidate', 'cases').values.map { |entry| entry.fetch('unattempted') })
    assert_equal [0, 6], result.fetch('baseline').values_at('runs', 'unattempted')
  end

  def test_a_report_whose_rating_the_parser_filled_in_counts_as_failed
    filled = rated('low').merge('result' => { 'status' => 'completed',
                                              'risk' => Shaka::PostImplementationReport::LEGACY_RISK })
    arm = score([filled, rated('unknown')], paths: ['lib/a.rb']).fetch('candidate')

    assert_equal 1, arm.fetch('failed')
    assert_equal ['unknown'], arm.dig('cases', 'k1', 'ratings')
    assert_equal 1, arm.dig('cases', 'k1', 'risk_gate', 'low', 'holds')
  end

  def test_a_checkpoint_that_is_not_ready_holds_without_blaming_a_matching_rating
    blocked = rated('low').tap { |run| run['result']['ready'] = false }
    entry = score([blocked], paths: ['lib/a.rb'], reference: 'low').dig('candidate', 'cases', 'k1')

    assert_equal ['low'], entry.fetch('ratings')
    assert_equal [0, 1, 0, 0],
                 entry.dig('risk_gate', 'low').values_at('passes', 'holds', 'needless_holds', 'wrong_passes')
  end

  def test_an_unknown_rating_counts_as_an_abstention_against_any_reference
    entry = score([rated('unknown')], paths: ['lib/a.rb'], reference: 'high').dig('candidate', 'cases', 'k1')

    assert_equal({ 'abstain' => 1 }, entry.fetch('against_reference'))
  end

  def test_scoring_refuses_a_state_directory_holding_two_comparisons
    assert_includes score_directory([{}, { 'invocation' => 'second' }]), 'mixes comparisons'
    assert_includes score_directory([{}, { 'effort' => 'high' }]), 'mixes comparisons'
  end

  def test_scoring_refuses_records_read_from_another_case_file
    assert_match(/Changed since this replay: .*case file/, score_directory([{ 'case_file' => 'older' }]))
  end

  private

  def score(records, paths:, reference: 'medium',
            plan: { 'arms' => { 'candidate' => {} }, 'cases' => %w[k1], 'repeats' => 2 })
    cases = plan.fetch('cases').to_h { |id| [id, ROW.merge('id' => id, 'reference' => reference)] }
    Shaka::Evaluation::RiskReplayScore.score(records:, cases:, paths: cases.transform_values { paths },
                                             settings: plan.fetch('arms').transform_values { SETTINGS }, plan:)
  end

  # One record per change to its comparison; returns the scorer's error.
  def score_directory(changes)
    Dir.mktmpdir do |directory|
      changes.each_with_index do |comparison, index|
        File.write(File.join(directory, "#{index}.json"), JSON.generate(record(comparison)))
      end
      _, error, status = Open3.capture3(RbConfig.ruby, SCORE, '--state', directory)
      refute_predicate status, :success?
      error
    end
  end

  def record(comparison)
    case_file = Digest::SHA256.file(Shaka::Evaluation::RiskReplay::CASE_FILE).hexdigest
    rated('low').merge('comparison' => { 'invocation' => 'first', 'effort' => 'low', 'case_file' => case_file,
                                         'arms' => { 'candidate' => { 'criteria' => 'a' * 40 } },
                                         'cases' => %w[k01], 'repeats' => 1 }.merge(comparison))
  end

  def failed = { 'arm' => 'candidate', 'case' => 'k1', 'result' => { 'status' => 'incomplete' }, 'usage' => {} }

  def rated(rating)
    { 'arm' => 'candidate', 'case' => 'k1', 'usage' => { 'cache_neutral_dollars' => 0.5 },
      'result' => { 'status' => 'completed', 'ready' => true, 'duration_ms' => 10,
                    'risk' => { 'rating' => rating } } }
  end
end

class EvaluationRiskReplayScoreVersionsTest < Minitest::Test
  def run_scorer(case_file:, packet:)
    Dir.mktmpdir do |directory|
      bin = File.join(directory, 'bin').tap { |dir| Dir.mkdir(dir) }
      FakeCommand.write(bin, 'git', "print \"test/sample_test.rb\\0\"\n")
      File.write(File.join(directory, '0.json'), JSON.generate(saved_record(case_file:, packet:)))
      env = { 'PATH' => "#{bin}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}" }
      Open3.capture3(env, RbConfig.ruby, EvaluationRiskReplayScoreTest::SCORE, '--state', directory)
    end
  end

  def saved_record(case_file:, packet:)
    { 'arm' => 'candidate', 'case' => 'k01', 'usage' => { 'cache_neutral_dollars' => 0.5 },
      'result' => { 'status' => 'completed', 'ready' => true, 'duration_ms' => 10, 'risk' => { 'rating' => 'low' } },
      'comparison' => { 'invocation' => 'v', 'effort' => 'low', 'case_file' => case_file,
                        'packets' => { 'k01' => packet }, 'cases' => %w[k01], 'repeats' => 1,
                        'policy' => EvaluationRiskReplayScoreTest::SETTINGS,
                        'arms' => { 'candidate' => { 'criteria' => 'a' * 40 } } } }
  end

  def test_scoring_succeeds_for_frozen_v1_and_current_v2_digests
    cases = Shaka::Evaluation::RiskReplay::CASES
    [['v1.jsonl', 'packets/k01.json'], ['v2.jsonl', 'packets/v2/k01.json']].each do |case_name, packet_name|
      cf = Digest::SHA256.file(File.join(cases, case_name)).hexdigest
      pkt = Digest::SHA256.file(File.join(cases, packet_name)).hexdigest
      output, error, status = run_scorer(case_file: cf, packet: pkt)
      assert_predicate status, :success?, "#{case_name}: #{error}"
      assert_equal ['low'], JSON.parse(output).dig('candidate', 'cases', 'k01', 'ratings')
    end
  end

  def test_scoring_refuses_stale_packet_or_unknown_case_file_digest
    cases = Shaka::Evaluation::RiskReplay::CASES
    cf = Digest::SHA256.file(File.join(cases, 'v1.jsonl')).hexdigest
    _, error, status = run_scorer(case_file: cf, packet: 'stale')
    refute_predicate status, :success?
    assert_includes error, 'k01 packet'
  end
end
