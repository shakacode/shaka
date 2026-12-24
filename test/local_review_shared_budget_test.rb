# frozen_string_literal: true

require_relative 'local_review_budget_test'

module LocalReviewSharedBudgetSteps
  include LocalReviewBudgetSteps

  LIMIT = { max_review_executions: 3, budget_reason: 'Three starts authorized' }.freeze

  private

  def beside(name) = File.join(File.dirname(@ledger), name)

  def other_ledger = @ledger = beside('after-rebase.json')

  def shared = JSON.parse(File.read(beside('task-budget.json')))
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

  def test_a_ledger_from_before_the_task_count_joins_it_once
    in_loop do |head|
      loop_round(head, findings: 0)
      File.write(@ledger, JSON.generate(stored.except('task_counted')))
      FileUtils.rm(beside('task-budget.json'))
      loop_round(next_head(1), findings: 0)
      loop_round(next_head(2), findings: 0)
      assert_equal({ 'used' => 3 }, shared)
    end
  end

  def test_a_spent_limit_from_before_the_task_count_reaches_a_new_ledger
    in_loop do |head|
      loop_round(head, findings: 0, max_review_executions: 1, budget_reason: 'One start')
      File.write(@ledger, JSON.generate(stored.except('task_counted')))
      FileUtils.rm([beside('task-budget.json'), @trace])
      2.times do
        assert_refused(head, 'Task review execution budget (1) reached')
        other_ledger
      end
      refute_path_exists @trace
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
