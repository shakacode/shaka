# frozen_string_literal: true

require 'digest'
require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/risk_replay'

# Staging a rubric comparison: one private copy of the installed skill per arm, differing only in the rubric.
class EvaluationRiskReplayStagingTest < Minitest::Test
  INPUTS = Shaka::Evaluation::RiskReplayInputs
  RUBRIC = INPUTS::RUBRIC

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
      helper = installed(root, 'old rubric')
      staged = INPUTS.stage(helper, File.join(root, 'run'), 'new')
      shared = INPUTS.stage(helper, File.join(root, 'model'), nil)
      File.write(File.join(root, 'installed/skills/shaka', RUBRIC), 'edited mid-run')

      assert_equal({ baseline: 'old rubric', candidate: 'old rubric' }, contents(shared, RUBRIC))
      assert_equal Digest::SHA256.hexdigest('old rubric'), INPUTS.rubric_digest(staged.fetch(:baseline))
    end
  end

  def test_an_update_to_the_installation_between_the_two_copies_reaches_neither_arm
    Dir.mktmpdir do |root|
      helper = installed(root, 'old rubric')
      update = -> { File.write(File.join(root, 'installed/skills/shaka/lib/report.rb'), 'an updated parser') }
      staged = around_each_copy(after: update) { INPUTS.stage(helper, File.join(root, 'run'), 'new') }

      assert_equal(['the report parser'], contents(staged, 'lib/report.rb').values.uniq)
    end
  end

  def test_wording_the_installation_takes_on_just_before_the_copy_is_refused_as_nothing_to_compare
    Dir.mktmpdir do |root|
      helper = installed(root, 'old rubric')
      edit = -> { File.write(File.join(root, 'installed/skills/shaka', RUBRIC), 'new') }

      error = assert_raises(ArgumentError) do
        around_each_copy(before: edit) { INPUTS.stage(helper, File.join(root, 'run'), 'new') }
      end

      assert_includes error.message, 'nothing to compare'
    end
  end

  def test_a_candidate_rubric_that_matches_the_installed_one_stops_before_any_spend
    Dir.mktmpdir do |root|
      error = refusal(rubric_replay(installed(root, 'one rubric'), root, 'one rubric'))

      assert_includes error.message, 'matches the installed one; nothing to compare'
    end
  end

  def test_a_candidate_rubric_with_no_words_stops_before_any_spend
    Dir.mktmpdir do |root|
      helper = installed(root, 'old rubric')

      ['', " \n\t", "\u00A0\n", "\u3000", "\xFF".b].each do |rubric|
        assert_includes refusal(rubric_replay(helper, root, rubric)).message,
                        'The candidate rubric holds no words or is not UTF-8 text'
        assert_empty Dir.children(File.join(root, 'state'))
      end
    end
  end

  def test_a_helper_whose_rubric_is_missing_or_has_no_words_stops_before_any_spend
    Dir.mktmpdir do |root|
      helper = installed(root, "\u00A0\n")
      empty = refusal(rubric_replay(helper, root, 'new')).message
      File.delete(File.join(root, 'installed/skills/shaka', RUBRIC))

      assert_includes empty, "The helper's rubric at #{RUBRIC} holds no words or is not UTF-8 text"
      assert_includes refusal(rubric_replay(helper, root, 'new')).message, "The helper holds no rubric at #{RUBRIC}"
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

  # Changes the installation just before or just after each copy staging makes, as a concurrent update would.
  def around_each_copy(before: -> {}, after: -> {})
    original = FileUtils.method(:cp_r)
    FileUtils.define_singleton_method(:cp_r) do |*arguments, **options|
      before.call
      original.call(*arguments, **options).tap { after.call }
    end
    yield
  ensure
    FileUtils.define_singleton_method(:cp_r, original)
  end

  def contents(staged, name) = staged.transform_values { |helper| File.read(File.join(INPUTS.skill(helper), name)) }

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
end
