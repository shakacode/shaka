# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../skills/shaka/lib/shaka/usage/review_cost_history'

class ReviewCostOverlapTest < Minitest::Test
  Round = Shaka::ReviewCostTables::Round
  SHA = 'a' * 40

  def native(contribution: 'review', commits: [SHA], provider: 'openai', tokens: 'UNKNOWN')
    column = Shaka::LocalReviewUsage::METRICS.keys.to_h { |field| [field, tokens] }
    { 'identity' => { 'contribution' => contribution, 'commits' => commits },
      'columns' => [column.merge('label' => 'native', 'provider' => provider, 'usd' => '$1.00')] }
  end

  def round(tokens, cost) = Round.new(SHA, 'openai', Shaka::ReviewCostSnapshot.fingerprint(tokens), cost)

  def test_copies_across_ledgers_with_different_counter_text_do_not_add_two_charges
    ledgers = { 'a' => [round('UNKNOWN', '$0.24')], 'b' => [round('300 input', '$0.24')] }
    extra, note = Shaka::ReviewCostHistory.new(ledgers, '').reconcile([])
    assert_equal([nil, nil], extra.map { |entry| entry['usd'] })
    assert_includes note, '2 have unknown'
  end

  def test_missing_counters_do_not_identify_a_paid_native_review
    entry = native
    text = Shaka::LocalReviewUsage.tokens(entry)
    extra, note = Shaka::ReviewCostHistory.new({ 'a' => [round(text, nil)] }, '').reconcile([entry])
    assert_equal([nil], extra.map { |col| col['usd'] })
    assert_includes note, '$1.00+ estimated'
    assert_includes note, '1 have unknown'
  end

  def test_ambiguous_native_coverage_leaves_a_gap
    [native, native(commits: []), native(provider: 'UNKNOWN'), native(contribution: 'shared-planning')].each do |entry|
      extra, = Shaka::ReviewCostHistory.new({ 'a' => [round('300 input', '$0.24')] }, '').reconcile([entry])
      assert_equal([nil], extra.map { |col| col['usd'] })
    end
  end

  def test_a_sparse_native_charge_cannot_close_an_unpriced_round
    entry = native
    entry['columns'].first['input'] = '300'
    tokens = Shaka::LocalReviewUsage.tokens(entry)
    _, note = Shaka::ReviewCostHistory.new({ 'a' => [round(tokens, nil)] }, '').reconcile([entry])
    assert_includes note, '1 have unknown'
  end

  def test_the_same_native_counters_on_a_rebased_commit_cannot_add_a_second_charge
    entry = native(commits: ['b' * 40], tokens: '300')
    _, note = Shaka::ReviewCostHistory.new({ 'a' => [round('300 input', '$0.24')] }, '').reconcile([entry])
    assert_includes note, '$1.00+ estimated'
  end

  def test_a_snapshot_example_outside_the_usage_disclosure_cannot_supply_costs
    body = "<!-- shaka:begin -->\n```text\n<!-- shaka:review-costs:v1 {} -->\n```\n<!-- shaka:end -->"
    assert_nil Shaka::ReviewCostSnapshot.load('body' => body)
  end

  def test_conflicting_disclosure_openings_cannot_drop_the_snapshot
    opener = Shaka::UsageDetailsBlock::OPENING
    body = "<!-- shaka:begin -->\n#{opener}\n#{opener}\n<!-- shaka:review-costs:v1 [] -->\n<!-- shaka:end -->"
    assert_raises(Shaka::Error) { Shaka::ReviewCostSnapshot.load('body' => body) }
  end

  def test_round_accepts_the_publishers_abbreviated_estimate
    assert_equal '$0.24', Shaka::ReviewCostTables.amount('$0.24 est.')
  end
end
