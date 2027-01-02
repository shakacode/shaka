# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/risk_replay_score'

# What a scored comparison says the candidate arm changed: per-case moves and each arm's share of every level.
class EvaluationRiskReplayMovesTest < Minitest::Test
  SETTINGS = { 'high' => { 'ci_and_trust' => ['.github/workflows/**/*'] }, 'medium' => {}, 'max_risk' => 'low' }.freeze
  PLAN = { 'arms' => { 'baseline' => {}, 'candidate' => {} }, 'cases' => %w[k1], 'repeats' => 2 }.freeze

  def test_one_candidate_repeat_below_the_baselines_lowest_rating_moves_the_case_down
    move = moves(%w[high medium], %w[medium low])

    assert_equal 'down', move.fetch('rating')
    assert_equal({ 'baseline_passes' => 0, 'candidate_passes' => 1, 'newly_passes' => 'some_repeats' },
                 move.dig('risk_gate', 'low'))
    assert_equal({ 'baseline_passes' => 1, 'candidate_passes' => 2, 'newly_passes' => 'no' },
                 move.dig('risk_gate', 'medium'))
  end

  def test_spread_inside_the_baselines_own_range_is_not_a_move
    assert_equal 'same', moves(%w[low high], %w[medium medium]).fetch('rating')
    assert_equal 'up', moves(%w[low low], %w[low medium]).fetch('rating')
    assert_equal 'up', moves(%w[medium medium], %w[unknown medium]).fetch('rating')
  end

  def test_a_pass_in_every_candidate_repeat_that_the_baseline_never_had_is_new
    assert_equal 'every_repeat', moves(%w[medium medium], %w[low low]).dig('risk_gate', 'low', 'newly_passes')
  end

  def test_a_failed_or_unattempted_repeat_in_either_arm_leaves_the_move_unknown
    failed = { 'arm' => 'baseline', 'case' => 'k1', 'usage' => {}, 'result' => { 'status' => 'incomplete' } }
    unattempted = [rated('high', 'baseline'), rated('low'), rated('low')]

    [unattempted, unattempted + [failed]].each do |records|
      move = score(records).dig('moves', 'k1')

      assert_equal 'UNKNOWN', move.fetch('rating')
      assert_equal({ 'baseline_passes' => 0, 'candidate_passes' => 2, 'newly_passes' => 'UNKNOWN' },
                   move.dig('risk_gate', 'low'))
    end
  end

  def test_each_arm_counts_the_reviewers_ratings_apart_from_the_levels_merge_reads
    arm = score([rated('low'), rated('medium')], paths: ['.github/workflows/ci.yml']).fetch('candidate')

    assert_equal({ 'low' => 1, 'medium' => 1 }, arm.fetch('rating_counts'))
    assert_equal({ 'high' => 2 }, arm.fetch('level_counts'))
  end

  def test_shares_are_of_each_arms_own_rated_repeats
    arms = score([rated('low', 'baseline'), rated('unknown', 'baseline'), rated('low')])
    empty = score([rated('low')]).fetch('baseline')

    assert_equal({ 'low' => 0.5, 'unknown' => 0.5 }, arms.dig('baseline', 'rating_shares'))
    assert_equal({ 'low' => 1.0 }, arms.dig('candidate', 'rating_shares'))
    assert_equal({ 'low' => 0.5, 'high' => 0.5 }, arms.dig('baseline', 'level_shares'))
    assert_equal %w[UNKNOWN UNKNOWN], empty.values_at('rating_shares', 'level_shares')
  end

  def test_two_completed_ratings_for_the_same_repeat_cannot_fill_a_missing_one
    records = [rated('low'), rated('high')].map { |run| run.merge('repeat' => 0) }

    assert_raises(ArgumentError) { score(records) }
  end

  private

  # The move a two-repeat comparison reports for one case on a path no risk area raises.
  def moves(baseline, candidate)
    records = baseline.map { |rating| rated(rating, 'baseline') } + candidate.map { |rating| rated(rating) }
    score(records).dig('moves', 'k1')
  end

  def score(records, paths: ['lib/a.rb'])
    records = records.group_by { |run| run['arm'] }.values.flat_map do |runs|
      runs.each_with_index.map { |run, index| { 'repeat' => index }.merge(run) }
    end
    Shaka::Evaluation::RiskReplayScore.score(records:, cases: { 'k1' => { 'id' => 'k1', 'published' => 'low' } },
                                             paths: { 'k1' => paths }, plan: PLAN,
                                             settings: PLAN.fetch('arms').transform_values { SETTINGS })
  end

  def rated(rating, arm = 'candidate')
    { 'arm' => arm, 'case' => 'k1', 'usage' => {},
      'result' => { 'status' => 'completed', 'ready' => true, 'risk' => { 'rating' => rating } } }
  end
end
