# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/risk_replay'

# A rubric comparison from the command line and through each arm's checkpoint call.
class EvaluationRiskReplayRubricTest < Minitest::Test
  CLI = File.expand_path('../eval/bin/review-replay', __dir__)
  SKILL = File.expand_path('../skills/shaka', __dir__)
  RUBRIC = Shaka::Evaluation::RiskReplayInputs::RUBRIC
  ROW = { 'id' => 'k01', 'base' => 'b' * 40, 'head' => 'c' * 40 }.freeze
  RUBRIC_FLAGS = %w[--checkpoint-risk --effort low].freeze
  # Answers every call with the name of the copy it runs from and the Ruby its launcher was told to use.
  HELPER = <<~SH
    #!/bin/sh
    printf '{"ran":"%s","ruby":"%s"}' "$(basename "$(cd "$(dirname "$0")/../../.." && pwd)")" "$SHAKA_RUBY"
  SH

  def test_each_arm_rates_with_its_own_copy_and_the_ruby_running_the_replay
    Dir.mktmpdir do |scratch|
      ran = launched(replay(installed(scratch, HELPER), scratch), scratch)

      assert_equal(%w[baseline candidate].map { |arm| { 'ran' => arm, 'ruby' => RbConfig.ruby } }, ran)
    end
  end

  # The real skill, staged twice: the prompt each copy would send a checkpoint reviewer carries that arm's rubric.
  def test_each_staged_copy_of_the_real_skill_sends_its_own_rubric
    Dir.mktmpdir do |root|
      prompts = real_skill_prompts(root, "A candidate rubric line.\n")

      assert_includes prompts.fetch(:candidate), 'A candidate rubric line.'
      refute_includes prompts.fetch(:baseline), 'A candidate rubric line.'
      assert_includes prompts.fetch(:baseline), File.read(File.join(SKILL, RUBRIC))
    end
  end

  def test_a_candidate_rubric_must_be_the_only_difference_between_the_arms
    error, status = preview(*RUBRIC_FLAGS, '--candidate-model', 'another')

    refute_predicate status, :success?
    assert_includes error, 'Change one axis'
  end

  def test_a_candidate_rubric_is_refused_outside_a_checkpoint_risk_replay
    error, status = preview('--effort', 'low')

    refute_predicate status, :success?
    assert_includes error, 'Use --candidate-rubric only with --checkpoint-risk'
  end

  def test_a_rubric_comparison_needs_one_explicit_effort_for_both_arms
    error, status = preview('--checkpoint-risk')

    refute_predicate status, :success?
    assert_includes error, 'Set the same explicit --effort for both prompt arms'
  end

  private

  # An installed skill holding a rubric and the given helper script; returns the helper.
  def installed(scratch, script)
    skill = File.join(scratch, 'installed/skills/shaka')
    { 'config/post-implementation-risk.md' => 'old rubric', 'scripts/shaka' => script }.each do |name, text|
      FileUtils.mkdir_p(File.dirname(File.join(skill, name)))
      File.write(File.join(skill, name), text)
    end
    File.join(skill, 'scripts/shaka').tap { |helper| File.chmod(0o700, helper) }
  end

  # A rubric comparison that makes each arm's real checkpoint call, with no fixture, budget or model.
  def replay(helper, scratch)
    arm = { model: 'a' }
    replay = Shaka::Evaluation::RiskReplay.new(reviewer: 'openai/codex', helper:, directory: scratch,
                                               candidate_rubric: 'new rubric', baseline: arm, candidate: arm)
    state = { '@scratch' => scratch, '@environment' => {}, '@budget' => budget, '@packets' => { 'k01' => 'packet' } }
    state.each { |name, value| replay.instance_variable_set(name, value) }
    replay.define_singleton_method(:reserve_call) { |*| 'id' }
    replay.define_singleton_method(:usage_for) { |_result| { 'cache_neutral_dollars' => 0 } }
    replay.define_singleton_method(:completed?) { |_result, _row| true }
    replay
  end

  # What each arm's checkpoint call returned, in arm order.
  def launched(replay, scratch)
    ran = []
    replay.define_singleton_method(:save_run) { |_id, _case, _arm, run| ran << run['result'].slice('ran', 'ruby') }
    replay.send(:with_helpers) do
      %i[baseline candidate].each { |arm| replay.send(:execute, ROW, arm, scratch, 'd' * 40) }
    end
    ran
  end

  # Each arm's checkpoint prompt from a staged copy of this checkout's skill, with the given candidate rubric.
  def real_skill_prompts(root, rubric)
    FileUtils.mkdir_p(File.join(root, 'installed/skills'))
    FileUtils.cp_r(SKILL, File.join(root, 'installed/skills/shaka'))
    helper = File.join(root, 'installed/skills/shaka/scripts/shaka')
    Shaka::Evaluation::RiskReplayInputs.stage(helper, File.join(root, 'run'), rubric).transform_values { |staged| checkpoint_prompt(staged) }
  end

  # The checkpoint prompt a helper prints for this checkout, which needs no reviewer or model.
  def checkpoint_prompt(helper)
    arguments = ['prompt', 'show', 'checkpoint', '--root', File.expand_path('..', __dir__), '--local']
    output, error, status = Open3.capture3({ 'SHAKA_RUBY' => RbConfig.ruby }, helper, *arguments)
    assert_predicate status, :success?, error
    output
  end

  def budget
    Object.new.tap do |budget|
      budget.define_singleton_method(:settle) { |**| false }
    end
  end

  # Previews a rubric comparison with the given flags; returns its error output and status.
  def preview(*flags)
    Dir.mktmpdir do |scratch|
      rubric = File.join(scratch, 'rubric.md').tap { |path| File.write(path, 'new rubric') }
      arguments = ['--helper', installed(scratch, "#!/bin/sh\n"), '--candidate-rubric', rubric, '--state',
                   Dir.mktmpdir('state', scratch), '--reviewer', 'openai/codex', '--criteria', 'a' * 40,
                   '--baseline-model', 'a', '--candidate-model', 'a', '--preview', *flags]
      _, error, status = Open3.capture3(RbConfig.ruby, CLI, *arguments)
      [error, status]
    end
  end
end
