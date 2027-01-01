# frozen_string_literal: true

require 'digest'
require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/risk_replay'

# Staging a rubric comparison: one private copy of the installed skill per arm, differing only in the rubric.
class EvaluationRiskReplayStagingTest < Minitest::Test
  INPUTS = Shaka::Evaluation::RiskReplayInputs
  RUBRIC = INPUTS::RUBRIC
  SKILL = File.expand_path('../skills/shaka', __dir__)

  def test_each_arm_gets_a_runnable_copy_and_only_the_candidates_rubric_changes
    Dir.mktmpdir do |root|
      staged = INPUTS.stage(installed(root, 'old rubric'), File.join(root, 'run'), 'new')

      assert_equal({ baseline: 'old rubric', candidate: 'new' }, contents(staged, RUBRIC))
      assert_equal(['the report parser'], contents(staged, 'lib/report.rb').values.uniq)
      assert(staged.values.all? { |helper| File.executable?(helper) })
    end
  end

  def test_an_edit_to_the_installed_rubric_after_staging_reaches_neither_arm
    Dir.mktmpdir do |root|
      staged = INPUTS.stage(installed(root, 'old rubric'), File.join(root, 'run'), 'new')
      File.write(File.join(root, 'installed/skills/shaka', RUBRIC), 'edited mid-run')

      assert_equal Digest::SHA256.hexdigest('old rubric'), INPUTS.rubric_digest(staged.fetch(:baseline))
    end
  end

  def test_a_candidate_rubric_that_matches_the_installed_one_stops_before_any_spend
    Dir.mktmpdir do |root|
      error = refusal(rubric_replay(installed(root, 'one rubric'), root, 'one rubric'))

      assert_includes error.message, 'matches the installed one; nothing to compare'
    end
  end

  def test_a_helper_without_a_rubric_stops_before_any_spend
    Dir.mktmpdir do |root|
      helper = installed(root, 'old rubric')
      File.delete(File.join(root, 'installed/skills/shaka', RUBRIC))

      assert_includes refusal(rubric_replay(helper, root, 'new')).message, "The helper holds no rubric at #{RUBRIC}"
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

  private

  # An installed skill under root/installed holding one library file and the rubric; returns its helper.
  def installed(root, rubric)
    skill = File.join(root, 'installed/skills/shaka')
    { 'lib/report.rb' => 'the report parser', RUBRIC => rubric, 'scripts/shaka' => "#!/bin/sh\n" }.each do |name, text|
      FileUtils.mkdir_p(File.dirname(File.join(skill, name)))
      File.write(File.join(skill, name), text)
    end
    File.join(skill, 'scripts/shaka').tap { |helper| File.chmod(0o700, helper) }
  end

  def contents(staged, name) = staged.transform_values { |helper| File.read(File.join(INPUTS.skill(helper), name)) }

  # Each arm's checkpoint prompt from a staged copy of this checkout's skill, with the given candidate rubric.
  def real_skill_prompts(root, rubric)
    FileUtils.mkdir_p(File.join(root, 'installed/skills'))
    FileUtils.cp_r(SKILL, File.join(root, 'installed/skills/shaka'))
    helper = File.join(root, 'installed/skills/shaka/scripts/shaka')
    INPUTS.stage(helper, File.join(root, 'run'), rubric).transform_values { |staged| checkpoint_prompt(staged) }
  end

  # A rubric comparison that keeps its state under root/state and fails the test if it starts spending.
  def rubric_replay(helper, root, rubric)
    directory = File.join(root, 'state').tap { |path| FileUtils.mkdir_p(path) }
    arm = { criteria: 'a' * 40, model: 'a' }
    replay = Shaka::Evaluation::RiskReplay.new(reviewer: 'openai/codex', helper:, directory:,
                                               candidate_rubric: rubric, baseline: arm, candidate: arm)
    replay.define_singleton_method(:start_budget) { raise 'spent' }
    replay
  end

  # The error a replay raises when it refuses to run, with every settings commit holding the same policy.
  def refusal(replay)
    original = INPUTS.method(:policy)
    INPUTS.define_singleton_method(:policy) { |_source, _ref| {} }
    assert_raises(ArgumentError) { replay.run([]) }
  ensure
    INPUTS.define_singleton_method(:policy, original)
  end

  # The checkpoint prompt a helper prints for this checkout, which needs no reviewer or model.
  def checkpoint_prompt(helper)
    arguments = ['prompt', 'show', 'checkpoint', '--root', File.expand_path('..', __dir__), '--local']
    output, error, status = Open3.capture3({ 'SHAKA_RUBY' => RbConfig.ruby }, helper, *arguments)
    assert_predicate status, :success?, error
    output
  end
end
