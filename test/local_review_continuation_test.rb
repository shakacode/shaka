# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/local_review'

class LocalReviewContinuationTest < Minitest::Test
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

  def test_returned_defects_require_a_verified_change_of_tactic
    seed([[], %w[F4 F6 F7 F8 A B C], %w[F4 F6 F7 F8 D E]])

    packet = @ledger.continuation(head: sha(4), reviewers: 2)
    assert_equal %w[F4 F6 F7 F8], packet.fetch('returned_defects')
    assert_equal 'reconsider', packet.fetch('required_decision')
    assert_raises(Shaka::Error) { start(4) }
    record_reconsider(4)
    assert_raises(Shaka::Error) { start(5) }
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

  def test_round_eight_with_one_start_remaining_refuses_to_plan_a_pair
    seed([[], [], [], [], [], [], %w[F22 F26], %w[F22 F26 F30]], budget: { 'limit' => 18, 'used' => 17 })

    packet = @ledger.continuation(head: sha(9), reviewers: 2)
    assert_equal 'execution_budget', packet.fetch('budget_block')
    assert_raises(Shaka::Error) { record_reconsider(9) }
    assert_equal 17, JSON.parse(File.read(@path)).dig('task_budget', 'used')
  end

  def test_continuation_command_cannot_stop_with_a_fix_waiting_for_review
    seed([%w[F2]])
    input = File.join(@directory, 'decision.json')
    File.write(input, JSON.generate(decision('stop')))
    arguments = ['continuation', '--ledger', @path, '--head', sha(2), '--reviewers', '2']
    capture_io { assert_equal 0, Shaka::LocalReview.run(arguments) }
    _output, error = capture_io { assert_equal 1, Shaka::LocalReview.run(arguments + ['--content-file', input]) }
    assert_includes error, 'review the repair before stopping'
  end

  def test_late_approval_counts_preexisting_failed_starts
    seed(Array.new(8) { [] })
    failed = { 'attempted' => true, 'status' => 'not_completed' }
    File.write(@ledger.attempt_log, "#{JSON.generate(failed)}\n")
    @ledger.start!(base: BASE, head: sha(9), reviewer: REVIEWER,
                   budget: { limit: 18, reason: 'Maintainer approved eighteen starts total' })

    assert_equal 18, JSON.parse(File.read(@path)).dig('task_budget', 'used')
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
    { 'head' => head, 'reviewer' => reviewer, 'report' => report, 'findings' => findings }
  end

  def decision(value)
    { 'decision' => value, 'reason' => 'The reported compatibility failures affect normal calls.' }
  end

  def record_reconsider(number)
    @ledger.continuation(head: sha(number), reviewers: 2, decision: decision('reconsider').merge(
      'tactic' => 'Share setting resolution between launch and fallback.',
      'verification' => 'The launch-to-fallback regression passes on the repair commit.'
    ))
  end

  def start_pair(number)
    [REVIEWER, 'anthropic/claude'].each do |reviewer|
      start(number, reviewer)
      @ledger.finish!
    end
  end

  def start(number, reviewer = REVIEWER)
    @ledger.start!(base: BASE, head: sha(number), reviewer:)
  end
end
