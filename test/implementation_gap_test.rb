# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/usage/command'
require 'shaka/publication/publishing'
require 'shaka/publication/usage_details'

# A PR's cost must not look complete while the task owner knows some implementation went unmeasured.
class ImplementationGapTest < Minitest::Test
  COLUMN = { 'label' => 'gemini-4-argon-high implementation', 'provider' => 'google',
             'model' => 'gemini-4-argon-high', 'routed' => 'UNKNOWN', 'effort' => 'high', 'credits' => 'UNKNOWN',
             'usd' => '$2.000000', 'input' => '900', 'cached_input' => '80', 'output' => '40',
             'reasoning_output' => 'UNKNOWN', 'cache_writes' => 'UNKNOWN' }.freeze
  REASON = 'another session also worked on other PRs'
  HEADLINE = "$2.00+ (some implementation cost not counted: #{REASON})".freeze

  def record(responses: ['c1'], contribution: 'implementation', **column)
    USAGE_RECORD.merge('host' => 'antigravity', 'responses' => responses, 'contribution' => contribution,
                       'columns' => [COLUMN.merge(column.transform_keys(&:to_s))])
  end

  def usage(**fields) = { 'note' => '', 'records' => [record] }.merge(fields.transform_keys(&:to_s))
  def detail(usage) = Shaka::UsageDetails.new(usage).detail

  # Publishes `usage` over an earlier body, as `description` does.
  def republish(earlier, usage)
    body = [Shaka::Publishing::OPEN_MARK, detail(earlier)['body'], Shaka::Publishing::CLOSE_MARK].join("\n")
    content, = Shaka::UsageRecords.carry({ 'usage' => usage }, body)
    content.fetch('usage')
  end

  # Break: a fully priced report beside an unmeasured session read as the PR's whole cost.
  def test_a_declared_gap_marks_a_fully_priced_total_as_a_minimum
    assert_equal '$2.00', detail(usage)['estimate']
    shown = detail(usage(implementation_gap: REASON))
    assert_equal HEADLINE, shown['estimate']
    assert_includes shown['body'], '| Uncounted implementation work | — |'
    assert_includes shown['body'], '| **Total** | $2.00+ |'
  end

  # Break: pricing the last unpriced row would have hidden work that no report covers.
  def test_the_gap_survives_later_publications_that_price_every_row
    earlier = usage(implementation_gap: REASON, records: [record(usd: 'UNKNOWN')])
    once = republish(earlier, usage)
    assert_equal HEADLINE, detail(once)['estimate']
    assert_equal HEADLINE, detail(republish(once, usage(records: [record(responses: %w[c1 c2])])))['estimate']
  end

  def test_a_new_reason_replaces_the_old_one
    shown = detail(republish(usage(implementation_gap: REASON), usage(implementation_gap: 'a deleted session')))
    assert_equal '$2.00+ (some implementation cost not counted: a deleted session)', shown['estimate']
    refute_includes shown['body'], REASON
  end

  def test_only_false_clears_the_gap
    earlier = usage(implementation_gap: REASON)
    assert_equal HEADLINE, detail(republish(earlier, usage(implementation_gap: nil)))['estimate']
    cleared = republish(earlier, usage(implementation_gap: false))
    assert_equal '$2.00', detail(cleared)['estimate']
    refute_includes detail(cleared)['body'], 'Uncounted'
  end

  def test_a_gap_beside_review_cost_alone_says_no_implementation_is_counted
    shown = detail(usage(implementation_gap: REASON, records: [record(contribution: 'review')]))
    assert_equal "$2.00+ (implementation cost not counted: #{REASON})", shown['estimate']
  end

  # Break: a reason edited in the PR body went back into the cost line unchecked.
  def test_an_edited_saved_reason_must_be_replaced_or_cleared
    edited = republish(usage(implementation_gap: REASON), usage)
    edited['carried'] = edited['carried'].sub(REASON, 'Codex · shared')
    assert_raises(Shaka::Error) { detail(edited) }
    assert_equal HEADLINE, detail(edited.merge('implementation_gap' => REASON))['estimate']
    assert_equal '$2.00', detail(edited.merge('implementation_gap' => false))['estimate']
  end

  # Break: ` · ` stopped later ready times from reaching the cost line, and `~~~` opened a code fence.
  def test_a_reason_that_could_change_the_page_is_refused
    ['', "two\nlines", 'closes --> a comment', '<b>tag</b>', 'Codex · shared', '~~~ shared', 'x' * 101, true,
     3].each do |value|
      error = assert_raises(Shaka::Error, value.inspect) { detail(usage(implementation_gap: value)) }
      assert_includes error.message, 'implementation_gap'
    end
  end
end
