# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/risk_replay'

class EvaluationRiskReplayInputsTest < Minitest::Test
  ARMS = { baseline: { criteria: 'a' * 40, model: 'a' }, candidate: { criteria: 'b' * 40, model: 'b' } }.freeze

  def test_arms_with_different_policies_stop_before_any_spend
    replay = Shaka::Evaluation::RiskReplay.new(reviewer: 'openai/codex', **ARMS)
    replay.define_singleton_method(:start_budget) { raise 'spent' }
    policies = { 'a' * 40 => { 'max_risk' => 'low' }, 'b' * 40 => { 'max_risk' => 'medium' } }

    error = replace(:policy, ->(_source, ref) { policies.fetch(ref) }) do
      assert_raises(ArgumentError) { replay.run([]) }
    end

    assert_includes error.message, 'different risk areas or thresholds'
  end

  def test_the_checked_policy_is_recorded_for_scoring
    replay = Shaka::Evaluation::RiskReplay.new(reviewer: 'openai/codex', **ARMS)
    replace(:policy, ->(_source, _ref) { { 'max_risk' => 'low' } }) { replay.send(:same_policy!) }

    assert_equal({ 'max_risk' => 'low' }, replay.instance_variable_get(:@comparison)[:policy])
  end

  def test_a_disabled_checkpoint_settles_at_zero_spend
    replay = Shaka::Evaluation::RiskReplay.new(reviewer: 'openai/codex')

    usage = replay.send(:usage_for, { 'status' => 'opted_out', 'reason' => 'Selected checkpoint.enabled is false' })

    assert_equal({ 'cache_neutral_dollars' => 0, 'billed_dollars' => 0 }, usage)
  end

  def test_the_policy_read_ignores_replacement_refs_and_restores_the_environment
    ENV['GIT_NO_REPLACE_OBJECTS'] = nil
    inside = Shaka::Evaluation::RiskReplayInputs.isolated_git { ENV.fetch('GIT_NO_REPLACE_OBJECTS', nil) }

    assert_equal '1', inside
    assert_nil ENV.fetch('GIT_NO_REPLACE_OBJECTS', nil)
  end

  def test_tools_name_each_arms_helper_revision_and_rubric_and_report_unknown_for_a_missing_cli
    Dir.mktmpdir do |root|
      helpers = pair(root, 'old rubric', 'new rubric')
      File.delete(File.join(root, 'candidate/skills/shaka', Shaka::Evaluation::RiskReplayInputs::RUBRIC))
      tools = replace(:version, ->(_cli) { 'UNKNOWN' }) { Shaka::Evaluation::RiskReplayInputs.tools(helpers, 'codex') }

      assert_equal 'UNKNOWN', tools.fetch('cli')
      assert_equal({ 'revision' => 'UNKNOWN', 'rubric' => Digest::SHA256.hexdigest('old rubric') },
                   tools.dig('helpers', :baseline))
      assert_equal({ 'revision' => 'UNKNOWN', 'rubric' => 'UNKNOWN' }, tools.dig('helpers', :candidate))
    end
  end

  def test_helpers_that_differ_only_in_the_rubric_may_be_compared
    Dir.mktmpdir do |root|
      assert_nil Shaka::Evaluation::RiskReplayInputs.rubric_only!(pair(root, 'old rubric', 'new rubric'))
    end
  end

  def test_a_candidate_helper_with_any_other_difference_is_refused
    Dir.mktmpdir do |root|
      helpers = pair(root, 'old rubric', 'new rubric')
      File.write(File.join(root, 'candidate/skills/shaka/lib/report.rb'), 'a changed parser')
      File.write(File.join(root, 'candidate/skills/shaka/lib/extra.rb'), 'an added file')

      error = assert_raises(ArgumentError) { Shaka::Evaluation::RiskReplayInputs.rubric_only!(helpers) }

      assert_includes error.message, 'they also differ in lib/extra.rb, lib/report.rb'
    end
  end

  def test_a_candidate_helper_that_differs_beyond_the_rubric_stops_before_any_spend
    Dir.mktmpdir do |root|
      helpers = pair(root, 'old rubric', 'new rubric')
      File.write(File.join(root, 'candidate/skills/shaka/scripts/extra'), 'another change')
      replay = rubric_replay(helpers)

      error = replace(:policy, ->(_source, _ref) { {} }) { assert_raises(ArgumentError) { replay.run([]) } }

      assert_includes error.message, 'they also differ in scripts/extra'
    end
  end

  def test_helpers_holding_the_same_rubric_are_refused
    Dir.mktmpdir do |root|
      helpers = pair(root, 'one rubric', 'one rubric')

      error = assert_raises(ArgumentError) { Shaka::Evaluation::RiskReplayInputs.rubric_only!(helpers) }

      assert_includes error.message, 'nothing to compare'
    end
  end

  private

  # Each arm's helper, in two installed copies of the skill that hold one library file and the arm's rubric.
  def pair(root, baseline, candidate)
    { baseline:, candidate: }.to_h do |arm, rubric|
      skill = File.join(root, arm.to_s, 'skills/shaka')
      files = { 'lib/report.rb' => 'the report parser', Shaka::Evaluation::RiskReplayInputs::RUBRIC => rubric }
      files.each { |name, text| write(File.join(skill, name), text) }
      [arm, write(File.join(skill, 'scripts/shaka'), "#!/bin/sh\n")]
    end
  end

  def write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
    path
  end

  # A replay whose arms differ only in their helpers, and which fails the test if it starts spending.
  def rubric_replay(helpers)
    arms = helpers.to_h { |arm, helper| [arm, { criteria: 'a' * 40, model: 'a', helper: }] }
    replay = Shaka::Evaluation::RiskReplay.new(reviewer: 'openai/codex', helper: helpers.fetch(:baseline), **arms)
    replay.define_singleton_method(:start_budget) { raise 'spent' }
    replay
  end

  # Swaps one RiskReplayInputs function for the block's duration.
  def replace(name, implementation)
    inputs = Shaka::Evaluation::RiskReplayInputs
    original = inputs.method(name)
    inputs.define_singleton_method(name, &implementation)
    yield
  ensure
    inputs.define_singleton_method(name, original)
  end
end
