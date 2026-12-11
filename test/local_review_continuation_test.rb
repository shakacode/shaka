# frozen_string_literal: true

require_relative 'local_review_test'
require 'shaka/local_review'

module LocalReviewContinuationFixture
  BASE = '0' * 40
  REVIEWER = 'openai/codex'

  def setup
    @directory = Dir.mktmpdir
    @path = File.join(@directory, 'review.json')
    @ledger = Shaka::LocalReviewLedger.new(@path)
  end

  def teardown
    @ledger.finish!
    FileUtils.remove_entry(@directory)
  end

  private

  def sha(number) = format('%040x', number)

  def seed(batches, budget: nil)
    rounds = batches.each_with_index.flat_map do |ids, index|
      head = sha(index + 1)
      [round(head, REVIEWER, ids, sha(index + 2)), round(head, 'anthropic/claude', [], sha(index + 2))]
    end
    data = { 'base' => BASE, 'local_max_rounds' => 8, 'rounds' => rounds }
    data['task_budget'] = budget.merge('reason' => 'Maintainer approved overnight starts') if budget
    File.write(@path, JSON.generate(data))
  end

  def round(head, reviewer, ids, fix)
    report = File.join(@directory, "#{head}-#{reviewer.tr('/', '-')}.md")
    File.write(report, "REVIEWED #{head} BY #{reviewer} EFFORT UNKNOWN FINDINGS #{ids.length}\n")
    findings = ids.map do |id|
      { 'id' => id, 'class' => 'defect', 'summary' => "Compatibility case #{id}",
        'disposition' => 'fixed', 'commit' => fix }
    end
    { 'head' => head, 'reviewer' => reviewer, 'report' => report }.merge(ids.empty? ? {} : { 'findings' => findings })
  end

  def record_reconsider(number)
    @ledger.continuation(head: sha(number), reviewers: 2, tactic: {
                           'tactic' => 'Share setting resolution between launch and fallback.',
                           'verification' => 'The launch-to-fallback regression passes on the repair commit.'
                         })
  end

  def update_second_batch(disposition, note: nil)
    data = JSON.parse(File.read(@path))
    finding = data.fetch('rounds')[2].fetch('findings').first
    finding.delete('commit')
    finding['disposition'] = disposition
    finding['note'] = note if note
    File.write(@path, JSON.generate(data))
  end

  def start_pair(number)
    [REVIEWER, 'anthropic/claude'].each do |reviewer|
      start(number, reviewer)
      @ledger.append!(base: BASE, round: round(sha(number), reviewer, [], nil))
      @ledger.finish!
    end
  end

  def start(number, reviewer = REVIEWER)
    @ledger.start!(base: BASE, head: sha(number), reviewer:)
  end
end

class LocalReviewContinuationTest < Minitest::Test
  include LocalReviewContinuationFixture

  def test_returned_defects_require_a_verified_change_of_tactic
    seed([[], %w[F4 F6 F7 F8 A B C], %w[F4 F6 F7 F8 D E]])

    packet = @ledger.continuation(head: sha(4), reviewers: 2)
    assert_equal %w[F4 F6 F7 F8], packet.fetch('returned_defects')
    assert_raises(Shaka::Error) { start(4) }
    record_reconsider(4)
    assert_raises(Shaka::Error) { start(5) }
    start(4)
  end

  def test_dismissing_a_false_report_does_not_erase_the_earlier_fix
    seed([%w[F4], %w[F4], %w[F4]])
    update_second_batch('dismissed', note: 'The reported case still passes.')

    assert_equal ['F4'], @ledger.continuation(head: sha(4), reviewers: 2).fetch('returned_defects')
    assert_raises(Shaka::Error) { start(4) }
  end

  def test_pending_maintainer_decision_does_not_block_an_independent_repair
    seed([%w[F1], %w[F1 F2]])
    update_second_batch('decision_needed', note: 'The maintainer owns that choice.')

    assert_empty @ledger.continuation(head: sha(3), reviewers: 2).fetch('returned_defects')
    start(3)
  end

  def test_reopened_returned_defect_remains_active_after_an_independent_repair
    seed([%w[F1], %w[F1 F2], []])
    update_second_batch('open')

    assert_equal ['F1'], @ledger.continuation(head: sha(4), reviewers: 2).fetch('returned_defects')
    start(4)
  end

  def test_round_eight_can_review_a_repair_with_two_preapproved_starts_remaining
    seed([[], [], [], [], [], [], %w[F22 F26], %w[F22 F26 F30]], budget: { 'limit' => 19, 'used' => 17 })

    packet = @ledger.continuation(head: sha(9), reviewers: 2)
    assert_equal %w[F22 F26], packet.fetch('returned_defects')
    assert_equal 2, packet.fetch('budget').fetch('remaining')
    record_reconsider(9)
    start_pair(9)
    assert_raises(Shaka::LocalReviewLedger::RoundCap) { start(9) }
    assert_equal 19, JSON.parse(File.read(@path)).dig('task_budget', 'used')
  end

  def test_round_eight_reports_when_one_start_cannot_cover_the_pair
    seed([[], [], [], [], [], [], %w[F22 F26], %w[F22 F26 F30]], budget: { 'limit' => 18, 'used' => 17 })

    packet = @ledger.continuation(head: sha(9), reviewers: 2)
    assert_equal 'execution_budget', packet.fetch('budget_block')
    record_reconsider(9)
    assert_equal 17, JSON.parse(File.read(@path)).dig('task_budget', 'used')
  end

  def test_pending_count_covers_fresh_reviewers_even_on_a_reviewed_commit
    seed([[]], budget: { 'limit' => 3, 'used' => 2 })

    assert_nil @ledger.continuation(head: sha(1), reviewers: 1)['budget_block']
    assert_equal 'execution_budget', @ledger.continuation(head: sha(1), reviewers: 2)['budget_block']
  end

  def test_invalid_decision_file_does_not_become_a_packet_request
    seed([[]])
    input = File.join(@directory, 'decision.json')
    File.write(input, 'null')
    arguments = ['continuation', '--ledger', @path, '--head', sha(1), '--reviewers', '0', '--content-file', input]
    _output, error = capture_io { assert_equal 1, Shaka::LocalReview.run(arguments) }
    assert_includes error, 'Reconsideration must be an object.'
  end

  def test_projecting_late_approval_checks_the_pair_before_spending
    seed(Array.new(8) { [] })
    File.write(@ledger.attempt_log, "{\"attempted\":false,\"ledger_started\":true,\"status\":\"not_completed\"}\n")
    budget = { limit: 18, reason: 'Maintainer approved eighteen starts total' }
    packet = @ledger.continuation(head: sha(9), reviewers: 2, budget:)
    assert_equal 1, packet.dig('budget', 'remaining')
    assert_equal 'execution_budget', packet.fetch('budget_block')
    refute JSON.parse(File.read(@path)).key?('task_budget')
  end

  def test_ambiguous_legacy_failure_keeps_the_conservative_balance_and_tactic_gate
    seed([%w[F1], %w[F1]])
    File.write(@ledger.attempt_log, "{\"attempted\":false,\"failure_stage\":\"setup_failure\"}\n")
    budget = { limit: 6, reason: 'Six starts authorized' }

    packet = @ledger.continuation(head: sha(3), reviewers: 1, budget:)
    assert_equal 1, packet.dig('budget', 'remaining')
    assert_raises(Shaka::Error) { @ledger.start!(base: BASE, head: sha(3), reviewer: REVIEWER, budget:) }
    record_reconsider(3)
    @ledger.start!(base: BASE, head: sha(3), reviewer: REVIEWER, budget:)
  end

  def test_late_approval_counts_preexisting_failed_starts
    seed(Array.new(8) { [] })
    failed = { 'attempted' => false, 'status' => 'not_completed', 'failure_stage' => 'credentials_invalid' }
    File.write(@ledger.attempt_log, "#{JSON.generate(failed)}\n")
    @ledger.start!(base: BASE, head: sha(9), reviewer: REVIEWER,
                   budget: { limit: 19, reason: 'Maintainer approved nineteen starts total' })

    assert_equal 18, JSON.parse(File.read(@path)).dig('task_budget', 'used')
  end

  def test_verified_tactic_can_be_recorded_before_budget_extension
    seed([[], [], [], [], [], [], %w[F22], %w[F22]])
    record_reconsider(9)
    assert_raises(Shaka::LocalReviewLedger::RoundCap) { start(9) }
    @ledger.start!(base: BASE, head: sha(9), reviewer: REVIEWER,
                   budget: { limit: 18, reason: 'Maintainer authorized the repair pair' })
    assert_equal 17, JSON.parse(File.read(@path)).dig('task_budget', 'used')
  end
end

class LocalReviewContinuationInterruptedTest < Minitest::Test
  include LocalReviewContinuationFixture

  def test_recording_a_legacy_batch_keeps_a_stale_start
    seed([[]])
    path = stale_legacy_start

    @ledger.record!({ 'findings' => [] })
    refute_path_exists path
    budget = { limit: 3, reason: 'Include both reports and the stale start' }
    packet = @ledger.continuation(head: sha(2), reviewers: 1, budget:)
    assert_equal({ 'limit' => 3, 'used' => 3, 'remaining' => 0 }, packet.fetch('budget'))
    assert_raises(Shaka::LocalReviewLedger::RoundCap) do
      @ledger.start!(base: BASE, head: sha(2), reviewer: REVIEWER, budget:)
    end
  end

  def test_an_unreadable_legacy_log_blocks_adoption_but_not_unbudgeted_review
    seed([[]])
    File.write(@ledger.attempt_log, '{')
    start(2)
    @ledger.finish!
    assert_equal [3, true], JSON.parse(File.read(@path)).values_at('review_starts', 'legacy_start_count_unknown')
    budget = { limit: 5, reason: 'Request a late approval' }
    assert_raises(Shaka::LocalReviewLedgerBudget::UnreconciledStarts) do
      @ledger.continuation(head: sha(2), reviewers: 1, budget:)
    end
  end

  def test_late_approval_counts_a_start_without_a_terminal_report
    start(1)
    @ledger.finish!
    other = Shaka::LocalReviewLedger.new(@path)
    budget = { limit: 2, reason: 'Two starts including the interrupted review' }

    proposal = other.continuation(head: sha(1), reviewers: 2, budget:)
    assert_equal({ 'limit' => 2, 'used' => 1, 'remaining' => 1 }, proposal.fetch('budget'))
    assert_equal 'execution_budget', proposal.fetch('budget_block')
    other.start!(base: BASE, head: sha(1), reviewer: REVIEWER, budget:)
    other.finish!
    assert_raises(Shaka::LocalReviewLedger::RoundCap) { start(1) }
  end

  private

  def stale_legacy_start
    path = "#{@ledger.path}.running-#{'e' * 16}"
    File.write(path, '')
    data = JSON.parse(File.read(@path))
    data['running'] = [{ 'head' => sha(2), 'reviewer' => REVIEWER, 'lock' => path }]
    File.write(@path, JSON.generate(data))
    path
  end
end

class LocalReviewContinuationLaunchTest < Minitest::Test
  COMMAND = LocalReviewCodexTest::COMMAND

  include LocalReviewLoopSteps
  include LocalReviewFixture

  def teardown
    super
    Array(@results).each { |result| cleanup_artifacts(result) }
  end

  def test_budget_projection_after_the_first_launch_fails
    in_loop do |head|
      write_executable(@bin, 'codex', "#!/bin/sh\nexit 42\n")
      options = { ledger: @ledger, max_review_executions: 2, budget_reason: 'One pair' }
      _output, error, status = run_review(@root, @base, head, @bin, options)
      refute_predicate status, :success?, error
      assert_first_failure_balance(head)
    end
  end

  def assert_first_failure_balance(head)
    before = File.binread(@ledger)
    packet = Shaka::LocalReviewLedger.new(@ledger).continuation(head:, reviewers: 2)
    assert_nil packet.fetch('reviewed_head')
    assert_equal 'execution_budget', packet.fetch('budget_block')
    assert_equal 1, packet.dig('budget', 'remaining')
    assert_equal before, File.binread(@ledger)
  end

  def test_two_starts_allow_both_reports_on_the_same_commit
    in_loop do |head|
      loop_round(head, findings: 0, max_review_executions: 2, budget_reason: 'One pair')
      claude_round(head)
      stored = JSON.parse(File.read(@ledger))
      assert_equal 2, stored.dig('task_budget', 'used')
      assert_equal(%w[openai/codex anthropic/claude], stored.fetch('rounds').map { |entry| entry.fetch('reviewer') })
    end
  end
end
