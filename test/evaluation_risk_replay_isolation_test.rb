# frozen_string_literal: true

require 'digest'
require_relative 'test_helper'
require_relative '../eval/lib/shaka/evaluation/risk_replay'

# A rubric comparison leaves the installation as it found it and records the helper it copied.
class EvaluationRiskReplayIsolationTest < Minitest::Test
  INPUTS = Shaka::Evaluation::RiskReplayInputs
  RUBRIC = INPUTS::RUBRIC

  def test_a_rubric_linked_to_another_file_is_refused_and_the_file_is_left_alone
    Dir.mktmpdir do |root|
      helper = installed(root)
      shared = File.join(root, 'shared-rubric.md').tap { |path| File.write(path, 'old rubric') }
      relink(File.join(root, 'installed/skills/shaka', RUBRIC), shared)

      assert_includes refusal(replay(helper, root)).message, "holds links, which a copy cannot isolate: #{RUBRIC}"
      assert_equal 'old rubric', File.read(shared)
      assert_empty Dir.children(File.join(root, 'state'))
    end
  end

  def test_a_linked_directory_inside_the_skill_is_refused
    Dir.mktmpdir do |root|
      helper = installed(root)
      config = File.join(root, 'installed/skills/shaka/config')
      FileUtils.mv(config, File.join(root, 'shared-config'))
      File.symlink(File.join(root, 'shared-config'), config)

      assert_includes refusal(replay(helper, root)).message, 'holds links, which a copy cannot isolate: config'
      assert_equal 'old rubric', File.read(File.join(root, 'shared-config/post-implementation-risk.md'))
    end
  end

  def test_copies_that_cannot_start_stop_the_replay_before_any_budget_is_reserved
    Dir.mktmpdir do |root|
      helper = installed(root)
      [-> { File.write(helper, "#!/bin/sh\nexit 1\n") }, -> { File.chmod(0o600, helper) }].each do |breakage|
        breakage.call

        assert_includes refusal(replay(helper, root)).message, 'The copied helper cannot run from the state directory'
      end
    end
  end

  def test_an_installation_that_changes_revision_during_the_copy_stops_before_any_spend
    Dir.mktmpdir do |root|
      revisions = %w[first second]

      error = refusal(replay(installed(root), root), revision: ->(_helper) { revisions.shift })

      assert_includes error.message, 'The installed helper changed while the replay copied it'
    end
  end

  def test_the_record_names_the_revision_read_before_the_copy_and_each_copys_rubric
    Dir.mktmpdir do |root|
      replay = replay(installed(root), root)

      with(revision: ->(_helper) { 'first' }, version: ->(_cli) { 'a cli' }) { replay.send(:with_helpers) { nil } }

      assert_equal({ 'helper' => 'first', 'cli' => 'a cli',
                     'rubrics' => { baseline: Digest::SHA256.hexdigest('old rubric'),
                                    candidate: Digest::SHA256.hexdigest('new') } },
                   replay.instance_variable_get(:@comparison)[:tools])
    end
  end

  private

  # An installed skill under root/installed holding the rubric and a helper; returns the helper.
  def installed(root)
    skill = File.join(root, 'installed/skills/shaka')
    { RUBRIC => 'old rubric', 'scripts/shaka' => "#!/bin/sh\n" }.each do |name, text|
      FileUtils.mkdir_p(File.dirname(File.join(skill, name)))
      File.write(File.join(skill, name), text)
    end
    File.join(skill, 'scripts/shaka').tap { |helper| File.chmod(0o700, helper) }
  end

  def relink(path, target)
    File.delete(path)
    File.symlink(target, path)
  end

  # A rubric comparison that keeps its state under root/state and fails the test if it starts spending.
  def replay(helper, root)
    directory = File.join(root, 'state').tap { |path| FileUtils.mkdir_p(path) }
    arm = { criteria: 'a' * 40, model: 'a' }
    replay = Shaka::Evaluation::RiskReplay.new(reviewer: 'openai/codex', helper:, directory:,
                                               candidate_rubric: 'new', baseline: arm, candidate: arm)
    replay.define_singleton_method(:start_budget) { raise 'spent' }
    replay
  end

  # The error a replay raises when it refuses to run, with every settings commit holding the same policy.
  def refusal(replay, **functions)
    with(policy: ->(_source, _ref) { {} }, **functions) { assert_raises(ArgumentError) { replay.run([]) } }
  end

  # Swaps RiskReplayInputs functions for the block's duration.
  def with(**functions)
    originals = functions.keys.to_h { |name| [name, INPUTS.method(name)] }
    functions.each { |name, implementation| INPUTS.define_singleton_method(name, &implementation) }
    yield
  ensure
    originals.each { |name, original| INPUTS.define_singleton_method(name, original) }
  end
end
