# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'
require 'shaka/hosts/claude_stop_hook_process'

class CliQaHandoffTest < Minitest::Test
  include CliRequiredLabelsFixture

  def test_an_unreadable_qa_record_keeps_the_stop_hooks_other_owed_work
    with_gate do |root, ref, _mutation|
      report = stop_handoff(root, ref, 'QA_RECORD_DENIED' => '403', 'PR_LABELS' => 'awaiting-qa')
      assert_includes report.fetch('owed'), report.fetch('requiredLabelsUnavailable')
      assert_match(/Cannot read the QA decision record/, report.fetch('requiredLabelsUnavailable'))
      assert_includes report.fetch('owed'), 'WIP Details is missing; publish it before stopping.'
      refute_includes report.fetch('owed'), 'Set the attention label for what the PR waits on.'
    end
  end

  def test_reapplying_approval_during_the_handoff_keeps_qa_pending
    with_gate do |root, ref, _mutation|
      env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-qa')
      approved = stop_handoff(root, ref, env)
      assert_match(/Clear awaiting-qa/, approved.fetch('owed').join)

      pending = stop_handoff(root, ref, env.merge(late_reapplication(root)))
      assert_equal ['qa-approved'], pending.fetch('requiredLabelsPending')
      refute_match(/Clear awaiting-qa/, pending.fetch('owed').join)
    end
  end

  def test_a_same_sha_repush_during_permissions_keeps_handoff_pending
    with_gate do |root, ref, _mutation|
      env = qa_env(event('qa-writer'), labels: 'qa-approved,awaiting-qa')
      race = { 'QA_LATE_ACTIVITY' => File.join(root, 'repushed'), 'QA_REPUSH_AT' => '2026-11-28T12:03:00Z' }
      pending = stop_handoff(root, ref, env.merge(race))
      assert_equal ['qa-approved'], pending.fetch('requiredLabelsPending')
      refute_match(/Clear awaiting-qa/, pending.fetch('owed').join)
    end
  end

  private

  def stop_handoff(root, ref, env)
    process = Shaka::ClaudeStopHookProcess
    path = { 'PATH' => "#{root}/fake-bin:#{ENV.fetch('PATH')}" }
    output = process::RUNNER.call(path.merge(env), RbConfig.ruby, process::HELPER, 'handoff', 'owner/repo', '1',
                                  '--head', HEAD, '--root', root, '--ref', ref, chdir: root)
    JSON.parse(output)
  end

  def late_reapplication(root)
    { 'QA_REAPPLIED' => File.join(root, 'late-reapplication'),
      'QA_LATE_EVENT' => JSON.generate([event('qa-writer', action: 'unlabeled'), event('qa-triage')]) }
  end
end
