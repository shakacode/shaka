# frozen_string_literal: true

require_relative 'local_review_budget_test'

module LocalReviewSharedBudgetSteps
  include LocalReviewBudgetSteps

  LIMIT = { max_review_executions: 3, budget_reason: 'Three starts authorized' }.freeze

  private

  def beside(name) = File.join(File.dirname(@ledger), name)

  def other_ledger = @ledger = beside('after-rebase.json')

  def shared = JSON.parse(File.read(beside('task-budget.json')))

  # Main moved: the task branch is rebuilt on the new base and pushed work stays at the old head.
  def change_base
    git!(@root, 'checkout', '--quiet', '-B', 'moved-main', @base)
    @base = next_head('main moved')
    git!(@root, 'checkout', '--quiet', '-B', 'task')
    other_ledger
    next_head('rebased change')
  end

  def refused_claude(head)
    trace = beside('refused-trace')
    fake_claude(@bin, head)
    output, _error, status = run_review(@root, @base, head, @bin, ledger: @ledger, reviewer: 'claude',
                                                                  env: { 'REVIEW_TRACE' => trace })
    refute_predicate status, :success?
    refute_path_exists trace
    JSON.parse(output)
  end

  def assert_refused_from(ledger, base, reason)
    @ledger = ledger
    @base = base
    assert_refused(next_head('after the base moved'), reason)
  end
end

# Break caught: a rebase or base change needs a new ledger, which used to start the task's limit again at zero.
class LocalReviewSharedBudgetTest < Minitest::Test
  include LocalReviewSharedBudgetSteps

  def test_starts_before_a_base_change_count_against_a_new_ledger
    in_loop do |head|
      loop_round(head, findings: 0, **LIMIT)
      claude_round(head)
      head = change_base
      loop_round(head, findings: 0)
      assert_cap(refused_claude(head), head)
      assert_equal 3, shared.fetch('used')
      assert_equal 1, stored.fetch('rounds').size
    end
  end

  def test_a_failed_launch_in_one_ledger_spends_the_shared_limit
    in_loop do |head|
      write_executable(@bin, 'codex', "#!/bin/sh\nexit 42\n")
      run_review(@root, @base, head, @bin, ledger: @ledger, max_review_executions: 1, budget_reason: 'One start')
      head = change_base
      assert_refused(head, 'Task review execution budget (1) reached')
    end
  end

  def test_a_first_limit_counts_every_earlier_ledger_and_failed_launch
    in_loop do |head|
      loop_round(head, findings: 0)
      write_executable(@bin, 'codex', "#!/bin/sh\nexit 42\n")
      run_review(@root, @base, next_head(1), @bin, ledger: @ledger)
      head = change_base
      assert_refused(head, 'cannot be lower than its 2 consumed starts', max_review_executions: 1, budget_reason: 'One')
      loop_round(head, findings: 0, **LIMIT)
      assert_equal 3, shared.fetch('used')
    end
  end

  def test_a_higher_total_from_one_ledger_applies_to_the_others_and_keeps_spent_starts
    in_loop do |head|
      first = @ledger
      loop_round(head, findings: 0, max_review_executions: 1, budget_reason: 'One start')
      other_ledger
      loop_round(head, findings: 0, **LIMIT)
      @ledger = first
      loop_round(next_head(1), findings: 0)
      assert_budget(3, 3)
    end
  end

  def test_two_ledgers_cannot_both_take_the_last_start
    in_loop do |head|
      ledgers = %w[a.json b.json].map { |name| Shaka::LocalReviewLedger.new(beside(name)) }
      results = ledgers.each_with_index.map { |ledger, index| concurrent_start(ledger, head, index) }.map(&:value)
      assert_equal %i[blocked started], results.sort
      assert_equal 1, shared.fetch('used')
    ensure
      ledgers&.each(&:finish!)
    end
  end

  private

  def assert_cap(result, head)
    assert_equal 'round_cap', result.fetch('failure_stage')
    refute result.fetch('attempted')
    assert_equal [head, 'UNKNOWN', 3, 3],
                 result.values_at('local_revision', 'published_revision', 'starts_used', 'starts_limit')
    assert_includes result.fetch('next_blocker'), 'higher total'
  end
end

class LocalReviewSharedBudgetGuardTest < Minitest::Test
  include LocalReviewSharedBudgetSteps

  def test_a_first_limit_counts_reviews_still_running_or_killed_in_another_ledger
    in_loop do |head|
      first = Shaka::LocalReviewLedger.new(@ledger)
      first.start!(base: @base, head:, reviewer: 'openai/codex')
      other_ledger
      assert_refused_total(head)
      first.instance_variable_get(:@held).each_value(&:close)
      assert_refused_total(head)
    end
  end

  def assert_refused_total(head)
    assert_refused(head, 'Task review execution budget (1) reached', max_review_executions: 1, budget_reason: 'One')
    refute_path_exists @trace
  end

  # Cleanup drops the killed review's mark when the next one ends, so only the task count remembers it.
  def test_a_killed_start_still_counts_after_another_review_cleans_up
    in_loop do |head|
      killed = Shaka::LocalReviewLedger.new(@ledger)
      killed.start!(base: @base, head:, reviewer: 'xai/grok')
      killed.instance_variable_get(:@held).each_value(&:close)
      loop_round(head, findings: 0)
      other_ledger
      assert_refused(head, 'execution budget (2) reached', max_review_executions: 2, budget_reason: 'Two')
    end
  end

  def test_a_task_without_a_limit_is_never_refused_over_a_lost_count
    in_loop do |head|
      loop_round(head, findings: 0)
      FileUtils.rm(beside('task-budget.json'))
      loop_round(next_head(1), findings: 0)
      assert_equal 2, shared.fetch('used')
    end
  end

  def test_a_damaged_or_rolled_back_limit_stops_the_next_start
    in_loop do |head|
      loop_round(head, findings: 0, **LIMIT)
      head = next_head(1)
      [nil, shared.merge('used' => 0), shared.merge('limit' => 0)].each do |record|
        File.write(beside('task-budget.json'), JSON.generate(record))
        assert_refused(head, 'Invalid task review budget')
      end
    end
  end

  # Break caught: a record that lost only its limit read as a plain count, so a new ledger started freely.
  def test_a_new_ledger_refuses_a_shared_limit_that_lost_a_field
    in_loop do |head|
      loop_round(head, findings: 0, max_review_executions: 1, budget_reason: 'One start')
      whole = shared
      other_ledger
      [whole.except('limit'), whole.except('reason'), whole.except('used'), { 'used' => -1 }].each do |damaged|
        assert_damage_refused(head, damaged)
      end
    end
  end

  def assert_damage_refused(head, damaged)
    FileUtils.rm_f(@trace)
    File.write(beside('task-budget.json'), JSON.generate(damaged))
    assert_refused(head, 'Invalid task review budget')
    assert_equal damaged, shared
    refute_path_exists @trace
  end

  def test_an_unreadable_limit_refuses_the_start
    in_loop do |head|
      File.write(beside('task-budget.json'), '{')
      result = JSON.parse(run_review(@root, @base, head, @bin, ledger: @ledger).first)
      assert_equal ['setup_failure', false], result.values_at('failure_stage', 'attempted')
    end
  end

  def test_a_ledger_cannot_take_the_budget_files_name
    in_loop do |head|
      %w[Task-Budget.json task-budget.json.lock].each do |name|
        @ledger = beside(name)
        assert_refused(head, 'is reserved')
      end
    end
  end
end

class LocalReviewRefusalSnapshotTest < Minitest::Test
  include LocalReviewSharedBudgetSteps

  def test_a_refused_start_on_another_base_keeps_the_base_a_ledger_reviewed
    in_loop do |head|
      loop_round(head, findings: 0)
      first = @ledger
      other_ledger
      loop_round(head, findings: 0, max_review_executions: 2, budget_reason: 'Two')
      assert_refused_from(first, head, 'Task review execution budget (2) reached')
      refute stored.key?('task_budget')
      assert_equal git!(@root, 'rev-parse', "#{head}^").strip, stored.fetch('base')
    end
  end

  def test_a_refused_retry_preserves_the_last_start_snapshot
    in_loop do |head|
      loop_round(head, findings: 0, max_review_executions: 2, budget_reason: 'Two')
      first = @ledger
      other_ledger
      loop_round(head, findings: 0)
      assert_refused_from(first, @base, 'Task review execution budget (2) reached')
      assert_budget(1, 2)
      assert_equal 2, shared.fetch('used')
    end
  end
end

# A ledger an earlier Shaka version wrote, or one left behind by a base change, may still start a review.
class LocalReviewEarlierLedgerTest < Minitest::Test
  include LocalReviewSharedBudgetSteps

  def test_sibling_starts_do_not_spend_an_earlier_private_limit
    in_loop do |head|
      first = earlier_ledger(head, max_review_executions: 2, budget_reason: 'Two starts')
      other_ledger
      head = advance(head, 2)
      @ledger = first
      loop_round(head, findings: 0)
      assert_budget(2, 2)
      assert_refused(next_head(3), 'Task review execution budget (2) reached')
      assert_equal({ 'used' => 3 }, shared)
    end
  end

  def test_an_older_live_review_blocks_the_first_total
    in_loop do |head|
      earlier = Shaka::LocalReviewLedger.new(@ledger)
      earlier.start!(base: @base, head:, reviewer: 'claude')
      remove_task_count
      write_executable(@bin, 'codex', "#!/bin/sh\nexit 42\n")
      assert_refused(head, 'Wait for', max_review_executions: 1, budget_reason: 'One start')
      refute_path_exists beside('task-budget.json')
    ensure
      earlier&.finish!
    end
  end

  def test_an_earlier_limit_binds_only_its_own_ledger
    in_loop do |head|
      earlier_ledger(head, max_review_executions: 2, budget_reason: 'Two starts')
      loop_round(next_head(1), findings: 0)
      assert_refused(next_head(2), 'Task review execution budget (2) reached')
      assert_equal({ 'used' => 2 }, shared)
      other_ledger
      loop_round(next_head(3), findings: 0)
      assert_equal({ 'used' => 3 }, shared)
    end
  end

  def test_an_earlier_ledger_on_a_new_base_asks_for_the_total_until_the_task_has_one
    in_loop do |head|
      first = earlier_ledger(head, **LIMIT)
      assert_refused_from(first, head, 'set the task total there again')
      other_ledger
      loop_round(next_head(2), findings: 0, **LIMIT)
      assert_refused_from(first, head, 'which keeps the task budget')
    end
  end

  # Break caught: the new total already left out the earlier starts, so returning here charged them to it again.
  def test_an_earlier_ledger_cannot_charge_its_starts_to_a_total_set_after_it
    assert_not_charged_again(**LIMIT)
  end

  def test_an_earlier_ledger_without_a_limit_cannot_charge_its_starts_either
    assert_not_charged_again
  end

  def test_a_new_total_covers_the_starts_an_earlier_ledger_recorded
    in_loop do |head|
      earlier_ledger(head, max_review_executions: 1, budget_reason: 'One start')
      loop_round(next_head(1), findings: 0, **LIMIT)
      other_ledger
      loop_round(next_head(2), findings: 0)
      assert_equal 3, shared.fetch('used')
      assert_refused(next_head(3), 'Task review execution budget (3) reached')
    end
  end

  private

  def assert_not_charged_again(**)
    in_loop do |head|
      first = earlier_ledger(head, **)
      other_ledger
      loop_round(head, findings: 0, max_review_executions: 2, budget_reason: 'Two of three left')
      assert_refused_from(first, @base, 'which keeps the task budget')
      assert_equal 1, shared.fetch('used')
      other_ledger
      loop_round(git!(@root, 'rev-parse', 'HEAD').strip, findings: 0)
      assert_equal 2, shared.fetch('used')
    end
  end

  # The state an earlier Shaka version leaves behind.
  def earlier_ledger(head, **)
    loop_round(head, findings: 0, **)
    remove_task_count
    @ledger
  end

  def remove_task_count
    File.write(@ledger, JSON.generate(stored.except('task_counted')))
    FileUtils.rm(beside('task-budget.json'))
  end
end

# At a cap, GitHub can still show an older head; the refusal names both.
class LocalReviewCapRevisionTest < Minitest::Test
  include LocalReviewBudgetSteps

  def test_the_cap_names_the_pushed_head_beside_the_local_one
    in_loop do |head|
      git!(@root, 'checkout', '--quiet', '-B', 'task')
      assert_equal 'none', capped(head).fetch('published_revision') if push_remote
      git!(@root, 'push', '--quiet', 'origin', 'task')
      local = next_head(1)
      assert_equal [local, head], capped(local).values_at('local_revision', 'published_revision')
    end
  end

  def test_a_repository_round_cap_reports_its_starts_without_a_total
    in_loop do |head|
      trusted = cap_settings_sha
      git!(@root, 'checkout', '--quiet', head)
      loop_round(head, findings: 0, criteria_ref: trusted)
      result = JSON.parse(run_review(@root, @base, next_head(1), @bin, ledger: @ledger, criteria_ref: trusted).first)
      assert_equal ['round_cap', 1], result.values_at('failure_stage', 'starts_used')
      refute result.key?('starts_limit')
      assert_includes result.fetch('next_blocker'), 'review.local_max_rounds'
    end
  end

  private

  def push_remote
    remote = File.join(File.dirname(@ledger), 'origin.git')
    git!(@root, 'init', '--quiet', '--bare', remote)
    git!(@root, 'remote', 'add', 'origin', remote)
    loop_round(git!(@root, 'rev-parse', 'HEAD').strip, findings: 0, max_review_executions: 1, budget_reason: 'One')
  end

  def capped(head)
    result = JSON.parse(run_review(@root, @base, head, @bin, ledger: @ledger, reviewer: 'claude').first)
    assert_equal 'round_cap', result.fetch('failure_stage'), result['reason']
    result
  end
end

class LocalReviewRestartTest < Minitest::Test
  include LocalReviewSharedBudgetSteps

  RESTART = { restart_after: 12, max_review_executions: 2, budget_reason: 'Maintainer chose a smaller fix' }.freeze

  def test_restart_of_old_budget_survives_rebase_and_reports_both_counts
    in_loop do |head|
      old_budget
      loop_round(head, findings: 0, **RESTART)
      assert_remaining
      head = change_base
      loop_round(head, findings: 0)
      result = refused_claude(head)
      assert_equal ['round_cap', 2, 2, 14, RESTART[:budget_reason]],
                   result.values_at('failure_stage', 'starts_used', 'starts_limit', 'lifetime_starts', 'restart_reason')
    end
  end

  def test_restart_preserves_reason_across_extensions_and_rejects_replay
    in_loop do |head|
      old_budget
      loop_round(head, findings: 0, **RESTART)
      head = next_head(1)
      assert_refused(head, 'Lifetime starts changed', **RESTART)
      loop_round(head, findings: 0, **LIMIT, since_restart: 12)
      assert_equal [14, 12, RESTART[:budget_reason], LIMIT[:budget_reason]],
                   shared.values_at('used', 'restart_after', 'restart_reason', 'reason')
    end
  end

  def test_restart_refuses_a_queued_limit_from_the_prior_direction
    in_loop do |head|
      old_budget
      loop_round(head, findings: 0, **RESTART, max_review_executions: 1)
      spent = shared
      other_ledger
      assert_refused(head, '--since-restart', max_review_executions: 12, budget_reason: 'Original plan')
      assert_refused(head, '--since-restart', **LIMIT, since_restart: 5)
      assert_equal spent, shared
      loop_round(head, findings: 0, **LIMIT, since_restart: 12)
    end
  end

  def test_restart_requires_a_reason_and_valid_count
    in_loop do |head|
      old_budget
      write_executable(@bin, 'codex', "#!/bin/sh\nexit 42\n")
      assert_refused(head, '--budget-reason', **RESTART.except(:budget_reason))
      assert_refused(head, '--budget-reason', **RESTART, budget_reason: ' ')
      assert_refused(head, '--restart-after', **RESTART, restart_after: '-1')
      assert_equal 12, shared.fetch('used')
    end
  end

  def test_restart_can_set_a_first_limit_after_uncapped_starts
    in_loop do |head|
      loop_round(head, findings: 0)
      loop_round(next_head(1), findings: 0)
      loop_round(next_head(2), findings: 0, **RESTART, restart_after: 2, max_review_executions: 1)
      assert_budget(3, 1)
      assert_refused(next_head(3), 'execution budget (1) reached')
    end
  end

  def test_restart_cannot_replace_a_damaged_record
    in_loop do |head|
      old_budget
      write_executable(@bin, 'codex', "#!/bin/sh\nexit 42\n")
      original = shared
      [{ restart_after: 1 }, { restart_after: 13, restart_reason: 'Future' }, { restart_reason: 'No offset' },
       { restart_after: 1, restart_reason: ' ' }].each do |fields|
        File.write(beside('task-budget.json'), JSON.generate(original.merge(fields)))
        assert_refused(head, 'Invalid task review budget', **RESTART)
      end
    end
  end

  def test_concurrent_restart_can_only_spend_one_authorization
    in_loop do |head|
      old_budget
      ledgers = %w[a.json b.json].map { |name| Shaka::LocalReviewLedger.new(beside(name)) }
      results = ledgers.map { |ledger| Thread.new { restart(ledger, head) } }.map(&:value)
      assert_equal %i[stale started], results.sort
      assert_equal 13, shared.fetch('used')
    ensure
      ledgers&.each(&:finish!)
    end
  end

  private

  def old_budget
    File.write(beside('task-budget.json'), JSON.generate(used: 12, limit: 12, reason: 'Original plan'))
  end

  def assert_remaining
    budget = stored.fetch('task_budget')
    bound = Shaka::LocalReviewBound.new([], nil, budget:)
    assert_includes bound.progress.last, 'slots remaining'
    notice = Shaka::LocalReviewBudget.notice(budget, completed: 1).join
    assert_includes notice, '1 of 2'
    assert_includes notice, '13'
  end

  def restart(ledger, head)
    budget = { limit: 1, reason: RESTART[:budget_reason], restart_after: 12 }
    ledger.start!(base: @base, head:, reviewer: 'openai/codex', budget:)
    :started
  rescue Shaka::Error => e
    raise unless e.message.include?('Lifetime starts changed')

    :stale
  end
end
