# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/risk_replay'

# A rubric comparison: the two arms run two installed copies of Shaka that differ only in the rating rubric.
class EvaluationRiskReplayRubricTest < Minitest::Test
  CLI = File.expand_path('../eval/bin/review-replay', __dir__)
  ROW = { 'id' => 'k01', 'base' => 'b' * 40, 'head' => 'c' * 40 }.freeze
  RUBRIC_FLAGS = %w[--checkpoint-risk --effort low].freeze

  def test_each_arm_rates_with_its_own_helper
    Dir.mktmpdir do |scratch|
      replay = replay(installed(scratch), scratch)
      saved = []
      replay.define_singleton_method(:save_run) { |_id, _case, arm, run| saved << [arm, run.dig('result', 'ran')] }

      %i[baseline candidate].each { |arm| replay.send(:execute, ROW, arm, scratch, 'd' * 40) }

      assert_equal [[:baseline, 'baseline'], [:candidate, 'candidate']], saved
    end
  end

  def test_a_candidate_helper_must_be_the_only_difference_between_the_arms
    error, status = preview(*RUBRIC_FLAGS, '--candidate-model', 'another')

    refute_predicate status, :success?
    assert_includes error, 'Change one axis'
  end

  def test_a_candidate_helper_is_refused_outside_a_checkpoint_risk_replay
    error, status = preview('--effort', 'low')

    refute_predicate status, :success?
    assert_includes error, 'Use --candidate-helper only with --checkpoint-risk'
  end

  def test_a_rubric_comparison_needs_one_explicit_effort_for_both_arms
    error, status = preview('--checkpoint-risk')

    refute_predicate status, :success?
    assert_includes error, 'Set the same explicit --effort for both prompt arms'
  end

  private

  # Two installed copies of the skill under scratch, by arm. Each helper answers every call with its arm's name.
  def installed(scratch)
    %i[baseline candidate].to_h do |arm|
      helper = File.join(scratch, arm.to_s, 'skills/shaka/scripts/shaka')
      FileUtils.mkdir_p(File.dirname(helper))
      File.write(helper, "#!/bin/sh\nprintf '{\"ran\":\"%s\"}' #{arm}\n")
      File.chmod(0o700, helper)
      [arm, helper]
    end
  end

  # A replay that makes each arm's real checkpoint call against the fake helpers, with no budget or model.
  def replay(helpers, scratch)
    arms = helpers.transform_values { |helper| { helper:, model: 'a' } }
    replay = Shaka::Evaluation::RiskReplay.new(reviewer: 'openai/codex', helper: helpers.fetch(:baseline),
                                               directory: scratch, **arms)
    state = { '@scratch' => scratch, '@environment' => {}, '@budget' => budget, '@packets' => { 'k01' => 'packet' } }
    state.each { |name, value| replay.instance_variable_set(name, value) }
    replay.define_singleton_method(:usage_for) { |_result| { 'cache_neutral_dollars' => 0 } }
    replay.define_singleton_method(:completed?) { |_result, _row| true }
    replay
  end

  def budget
    Object.new.tap do |budget|
      budget.define_singleton_method(:reserve) { 'id' }
      budget.define_singleton_method(:settle) { |**| false }
    end
  end

  # Previews a replay between two fake helpers with the given flags; returns its error output and status.
  def preview(*flags)
    Dir.mktmpdir do |scratch|
      helpers = installed(scratch)
      state = Dir.mktmpdir('state', scratch)
      arguments = ['--helper', helpers.fetch(:baseline), '--candidate-helper', helpers.fetch(:candidate), '--state',
                   state, '--reviewer', 'openai/codex', '--criteria', 'a' * 40, '--baseline-model', 'a',
                   '--candidate-model', 'a', '--preview', *flags]
      _, error, status = Open3.capture3(RbConfig.ruby, CLI, *arguments)
      [error, status]
    end
  end
end
