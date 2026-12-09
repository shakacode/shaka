# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'yaml'
require_relative 'review_workflow_helper'
require 'shaka/local_review/evidence'

class ReviewWorkflowTest < Minitest::Test
  include ReviewWorkflowHelper

  def setup
    @directory = Dir.mktmpdir('review-result')
    @summary = File.join(@directory, 'summary.md')
    @execution = File.join(@directory, 'execution.json')
    workflow = YAML.load_file(File.expand_path('../skills/shaka/config/claude-code-review.yml', __dir__))
    steps = workflow.dig('jobs', 'claude-review', 'steps')
    @script = steps.find { |step| step.dig('env', 'EXECUTION_FILE') }.fetch('run')
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_missing_execution_is_prominently_unavailable_not_completed
    output, status, summary = run_result

    refute_predicate status, :success?
    assert_includes output, '::error::'
    assert_includes summary, 'UNAVAILABLE'
    refute_includes summary, 'COMPLETED'
  end

  def test_failed_action_is_visible_even_without_execution
    _output, status, summary = run_result(outcome: 'failure')

    refute_predicate status, :success?
    assert_includes summary, 'UNAVAILABLE'
  end

  def test_missing_malformed_and_failed_results_cannot_report_completed
    [[], '{broken', [{ type: 'result' }], [result.merge(is_error: true)],
     [result.merge(subtype: 'error_max_turns')], [result.merge(num_turns: 0)]].each do |data|
      _output, status, summary = run_result(data)
      refute_predicate status, :success?, data.inspect
      assert_includes summary, 'UNAVAILABLE'
      refute_includes summary, 'COMPLETED'
    end
  end

  def test_successful_execution_without_a_visible_review_fails
    _output, status, summary = run_result([result])

    refute_predicate status, :success?
    assert_includes summary, 'UNAVAILABLE'
  end

  def test_current_bot_report_completes_the_check
    output, status, summary = run_result([result], comments: [report])

    assert_predicate status, :success?, output
    assert_includes summary, '**REPORT POSTED**'
    assert_includes summary, 'a' * 40
  end

  def test_failure_messages_cannot_be_mistaken_for_completed_reports
    ["Could not review #{'a' * 40}; no findings count is available",
     "Unable to post findings: 403 for #{'a' * 40}",
     "#{report.fetch('body')}Review could not be completed"].each do |body|
      _output, status, summary = run_result([result], comments: [report.merge('body' => body)])
      refute_predicate status, :success?
      assert_includes summary, 'UNAVAILABLE'
    end
  end

  def test_old_wrong_head_and_other_author_reports_fail
    [report.merge('created_at' => '2026-09-29T00:00:00Z'),
     report.merge('body' => report.fetch('body').sub('a' * 40, 'b' * 40)),
     report.merge('user' => { 'login' => 'other[bot]' })].each do |comment|
      _output, status, = run_result([result], comments: [comment])
      refute_predicate status, :success?
    end
  end

  def test_denials_name_tools_without_publishing_their_inputs
    denied = result.merge(permission_denials: [{ tool_name: 'Bash', tool_input: { command: 'private input' } }])
    _output, _status, summary = run_result([denied])

    assert_includes summary, 'Bash'
    refute_includes summary, 'private input'
  end

  def test_failed_execution_still_names_denied_tools_without_inputs
    denied = result.merge(is_error: true, subtype: 'error_max_turns',
                          permission_denials: [{ tool_name: 'Bash', tool_input: { command: 'private input' } }])
    _output, status, summary = run_result([denied], outcome: 'failure')
    refute_predicate status, :success?
    assert_includes summary, 'UNAVAILABLE'
    assert_includes summary, 'Bash'
    refute_includes summary, 'private input'
  end

  def test_a_bot_comment_without_a_findings_count_does_not_satisfy_review
    comment = report.merge('body' => "Could not review #{'a' * 40}")
    _output, status, = run_result([result], comments: [comment])

    refute_predicate status, :success?
  end

  def test_an_unreadable_comment_api_does_not_satisfy_review
    install_github([])
    File.write(File.join(@directory, 'gh'), "#!/bin/sh\nexit 1\n")
    File.write(@execution, JSON.generate([result]))
    environment = result_environment([result])
    output, status = Open3.capture2e(environment, 'bash', '-c', @script)

    refute_predicate status, :success?
    assert_includes output, 'Could not verify the PR report'
  end

  def test_missing_run_start_cannot_accept_a_report
    install_github([report])
    File.write(@execution, JSON.generate([result]))
    environment = result_environment([result]).merge('REVIEW_STARTED_AT' => '')
    output, status = Open3.capture2e(environment, 'bash', '-c', @script)

    refute_predicate status, :success?
    assert_includes output, 'Could not verify the PR report'
  end
end

class ReviewWorkflowModelTest < Minitest::Test
  include ReviewWorkflowHelper

  def setup
    @directory = Dir.mktmpdir('review-result-model')
    @summary = File.join(@directory, 'summary.md')
    @execution = File.join(@directory, 'execution.json')
    workflow = YAML.load_file(File.expand_path('../skills/shaka/config/claude-code-review.yml', __dir__))
    steps = workflow.dig('jobs', 'claude-review', 'steps')
    @script = steps.find { |step| step.dig('env', 'EXECUTION_FILE') }.fetch('run')
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_report_with_wrong_cli_is_unavailable
    comment = report.merge('body' => report.fetch('body').sub('BY claude', 'BY codex'))
    _output, status, summary = run_result([result], comments: [comment])

    refute_predicate status, :success?
    assert_includes summary, 'UNAVAILABLE'
  end

  def test_repository_workflow_can_review_with_its_existing_attestation
    workflow = YAML.load_file(File.expand_path('../.github/workflows/claude-code-review.yml', __dir__))
    steps = workflow.dig('jobs', 'claude-review', 'steps')
    @script = steps.find { |step| step.dig('env', 'EXECUTION_FILE') }.fetch('run')
    comment = report.merge('body' => "REVIEWED #{'a' * 40} BY anthropic/claude FINDINGS 0\n")
    output, status, summary = run_result([result], comments: [comment])

    assert_predicate status, :success?, output
    assert_includes summary, '**REPORT POSTED**'
  end

  def test_bot_report_with_model_in_identity_completes_the_check
    comment = report.merge(
      'body' => "Review depth: shaka. Model: claude-sonnet-5-5.\n\n" \
                "REVIEWED #{'a' * 40} BY claude/claude-sonnet-5-5 EFFORT medium FINDINGS 0 PROVIDER anthropic\n"
    )
    output, status, summary = run_result([result.merge(modelUsage: { 'claude-sonnet-5-5' => {} })],
                                         comments: [comment])

    assert_predicate status, :success?, output
    assert_includes summary, '**REPORT POSTED**'
    assert_includes summary, '(observed model: claude-sonnet-5-5)'
  end

  def test_a_hosted_attestation_with_conflicting_effort_is_unavailable
    [%w[high low], %w[high/extra high/extra]].each do |embedded, written|
      comment = report.merge(
        'body' => "REVIEWED #{'a' * 40} BY claude/sonnet##{embedded} EFFORT #{written} FINDINGS 0 PROVIDER anthropic\n"
      )
      _output, status, summary = run_result([result], comments: [comment])

      refute_predicate status, :success?
      assert_includes summary, 'UNAVAILABLE'
    end
  end

  def test_hosted_model_components_must_be_nonempty
    %w[sonnet/ /sonnet sonnet//latest].each do |model|
      body = "REVIEWED #{'a' * 40} BY claude/#{model} EFFORT low FINDINGS 0 PROVIDER anthropic\n"
      _output, status, summary = run_result([result], comments: [report.merge('body' => body)])

      refute_predicate status, :success?
      assert_includes summary, 'UNAVAILABLE'
    end
  end

  def test_hosted_and_ruby_footer_checks_agree_on_model_and_effort_grammar
    cases = [%w[claude UNKNOWN anthropic], %w[claude/api/Model-A#high high anthropic],
             %w[Claude/Model-A#high high anthropic], %w[CLAUDE/Model-A#high high Anthropic],
             %w[Claude/claude-opus-5[1m] high anthropic], %w[claude/api//Model-A high anthropic],
             %w[claude/Model-A#high low anthropic], %w[claude#high/extra high/extra anthropic],
             %w[claude#high#extra high anthropic], %w[claude/Model-A#high high openai]]
    cases.each do |identity, effort, provider|
      body = "REVIEWED #{'a' * 40} BY #{identity} EFFORT #{effort} FINDINGS 0 PROVIDER #{provider}\n"
      _output, status, = run_result([result], comments: [report.merge('body' => body)])

      assert_equal !Shaka::LocalReviewEvidence.attestation(body).nil?, status.success?, body
    end
  end

  def test_canonical_model_is_preferred_over_context_suffixed_usage_key
    usage = { 'claude-opus-5[1m]' => { 'canonicalModel' => 'claude-opus-5' } }
    output, status, summary = run_result([result.merge(modelUsage: usage)], comments: [report])

    assert_predicate status, :success?, output
    assert_includes summary, '(observed model: claude-opus-5)'
  end

  def test_raw_context_suffixed_usage_key_keeps_brackets_when_canonical_absent
    usage = { 'claude-opus-5[1m]' => {} }
    output, status, summary = run_result([result.merge(modelUsage: usage)], comments: [report])

    assert_predicate status, :success?, output
    assert_includes summary, '(observed model: claude-opus-5[1m])'
  end

  def test_missing_execution_model_reports_unknown_in_step_summary
    output, status, summary = run_result([result], comments: [report])

    assert_predicate status, :success?, output
    assert_includes summary, '(observed model: UNKNOWN)'
  end

  def test_packaged_workflow_requests_model_attestation
    packaged = File.read(File.expand_path('../skills/shaka/config/claude-code-review.yml', __dir__))

    expected = 'REVIEWED <full head SHA> BY claude/<model> EFFORT <effort> FINDINGS <integer> PROVIDER anthropic'
    assert_includes packaged, expected
  end
end
