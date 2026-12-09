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
    @ledger.planned_reviewers = 2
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
    record_reconsider(9)
    assert_raises(Shaka::LocalReviewLedger::RoundCap) { start(9) }
    assert_equal 17, JSON.parse(File.read(@path)).dig('task_budget', 'used')
  end

  def test_continuation_command_cannot_stop_with_a_fix_waiting_for_review
    seed([%w[F2]])
    input = File.join(@directory, 'decision.json')
    File.write(input, JSON.generate(decision('stop')))
    arguments = ['continuation', '--ledger', @path, '--head', sha(2), '--reviewers', '2']
    capture_io { assert_equal 0, Shaka::LocalReview.run(arguments) }
    _output, error = capture_io { assert_equal 1, Shaka::LocalReview.run(arguments + ['--content-file', input]) }
    assert_includes error, 'with the required reviewers before stopping'
  end

  def test_late_approval_counts_preexisting_failed_starts
    seed(Array.new(8) { [] })
    failed = { 'attempted' => true, 'status' => 'not_completed' }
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

  def test_later_approval_can_resume_a_paused_batch_at_the_round_cap
    seed(Array.new(8) { [] })
    @ledger.continuation(head: sha(9), reviewers: 2, decision: decision('ask'))
    assert_raises(Shaka::LocalReviewLedger::RoundCap) { start(9) }
    @ledger.continuation(head: sha(9), reviewers: 2, decision: decision('continue'))
    @ledger.start!(base: BASE, head: sha(9), reviewer: REVIEWER,
                   budget: { limit: 18, reason: 'Maintainer authorized the repair pair' })
    assert_equal 17, JSON.parse(File.read(@path)).dig('task_budget', 'used')
  end

  def test_ask_pauses_another_launch_for_the_same_head
    seed([[]])
    @ledger.continuation(head: sha(1), reviewers: 2, decision: decision('ask'))
    error = assert_raises(Shaka::Error) { start(1, 'xai/grok') }
    assert_includes error.message, 'continuation is ask'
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

  def test_one_start_refuses_the_batch_before_launch
    in_loop do |head|
      options = { ledger: @ledger, max_review_executions: 1, budget_reason: 'One start' }
      output, _error, status = run_review(@root, @base, head, @bin, options)
      refute_predicate status, :success?
      failure = JSON.parse(output)
      assert_equal 'round_cap', failure.fetch('failure_stage')
      refute failure.fetch('attempted')
      refute_path_exists @ledger
    end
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

  private

  def review_arguments(...) = super.push('--reviewers', '2')
end

class LocalReviewContinuationRenderingTest < Minitest::Test
  def test_decision_history_redacts_local_paths_and_keeps_prose_inert
    head = 'a' * 40
    entry = { 'head' => head, 'decision' => 'reconsider', 'reason' => 'Test with @test at C:\Users\private\checkout',
              'tactic' => 'Use /home/someone/private path', 'verification' => 'Checked <em>review run</em>' }
    links = Shaka::LocalReviewLinks.new(nil, nil, nil)
    rendered = Shaka::LocalReviewContinuationHistory.section({ 'continuations' => [entry] }, links).render.join("\n")

    assert_includes rendered, 'Test with @test at [path]'
    assert_includes rendered, 'Use [path]'
    refute_match(/Users|someone/, rendered)
  end
end
