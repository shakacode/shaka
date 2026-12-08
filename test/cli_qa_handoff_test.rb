# frozen_string_literal: true

require_relative 'cli_required_labels_fixture'
require 'shaka/hosts/claude_stop_hook_process'

class CliQaHandoffTest < Minitest::Test
  include CliRequiredLabelsFixture

  def test_an_unreadable_qa_record_keeps_the_stop_hooks_other_owed_work
    with_gate do |root, ref, _mutation|
      process = Shaka::ClaudeStopHookProcess
      env = { 'PATH' => "#{root}/fake-bin:#{ENV.fetch('PATH')}", 'QA_RECORD_DENIED' => '403' }
      output = process::RUNNER.call(env, RbConfig.ruby, process::HELPER, 'handoff', 'owner/repo', '1',
                                    '--head', HEAD, '--root', root, '--ref', ref, chdir: root)

      report = JSON.parse(output)
      assert_includes report.fetch('owed'), report.fetch('requiredLabelsUnavailable')
      assert_match(/Cannot read the QA decision record/, report.fetch('requiredLabelsUnavailable'))
      assert_includes report.fetch('owed'), 'WIP Details is missing; publish it before stopping.'
    end
  end
end
